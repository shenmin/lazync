unit nc_hash;

{$mode objfpc}{$H+}
{$Q-}
{$R-}

interface

uses
    Classes,
    SysUtils;

type
    { Incremental SHA-256 state. It can be serialized so a resumable upload can
      continue hashing after a server restart without rereading its data. }
    Tnc_sha256_context = record
        state : array[0..7] of LongWord;
        buffer : array[0..63] of Byte;
        buffer_len : Integer;
        total_len : QWord;
    end;

    { Returns true when a long hash should stop; the hash then raises EAbort. }
    Tnc_hash_cancel_query = function : Boolean of object;

procedure nc_sha256_init(out context : Tnc_sha256_context);
procedure nc_sha256_update(var context : Tnc_sha256_context; data : PByte;
    data_len : PtrUInt);
{ Returns the digest of everything added so far without changing context. }
function nc_sha256_final_hex(const context : Tnc_sha256_context) : string;
function nc_sha256_context_to_text(const context : Tnc_sha256_context) : string;
function nc_sha256_context_from_text(text : string;
    out context : Tnc_sha256_context) : Boolean;

function nc_sha256_string(value : string) : string;
function nc_sha256_file(file_path : string;
    cancel_query : Tnc_hash_cancel_query = nil) : string;
{ Hashes the whole stream from position 0 and leaves it at position 0. }
function nc_sha256_stream(stream : TStream;
    cancel_query : Tnc_hash_cancel_query = nil) : string;
{ Adds up to count bytes read from the stream's current position and returns
  how many were added. }
function nc_sha256_update_stream(var context : Tnc_sha256_context;
    stream : TStream; count : Int64;
    cancel_query : Tnc_hash_cancel_query = nil) : Int64;
function nc_is_sha256_hex(value : string) : Boolean;
function nc_hmac_sha256_string(key : string; value : string) : string;
function nc_pbkdf2_sha256(password : string; salt : string;
    iterations : Integer) : string;

implementation

const
    nc_hash_read_buffer_bytes = 1048576;
    nc_sha256_context_format = 'sha256v1';

type
    Tnc_sha256_digest = array[0..31] of Byte;
    Tnc_sha256_block = array[0..63] of Byte;

    Tnc_hmac_sha256_context = record
        inner_seed : Tnc_sha256_context;
        outer_seed : Tnc_sha256_context;
    end;

const
    nc_sha256_k : array[0..63] of LongWord = (
        $428a2f98, $71374491, $b5c0fbcf, $e9b5dba5,
        $3956c25b, $59f111f1, $923f82a4, $ab1c5ed5,
        $d807aa98, $12835b01, $243185be, $550c7dc3,
        $72be5d74, $80deb1fe, $9bdc06a7, $c19bf174,
        $e49b69c1, $efbe4786, $0fc19dc6, $240ca1cc,
        $2de92c6f, $4a7484aa, $5cb0a9dc, $76f988da,
        $983e5152, $a831c66d, $b00327c8, $bf597fc7,
        $c6e00bf3, $d5a79147, $06ca6351, $14292967,
        $27b70a85, $2e1b2138, $4d2c6dfc, $53380d13,
        $650a7354, $766a0abb, $81c2c92e, $92722c85,
        $a2bfe8a1, $a81a664b, $c24b8b70, $c76c51a3,
        $d192e819, $d6990624, $f40e3585, $106aa070,
        $19a4c116, $1e376c08, $2748774c, $34b0bcb5,
        $391c0cb3, $4ed8aa4a, $5b9cca4f, $682e6ff3,
        $748f82ee, $78a5636f, $84c87814, $8cc70208,
        $90befffa, $a4506ceb, $bef9a3f7, $c67178f2
    );

{ Processes whole 64-byte blocks directly from the caller's memory. RorDWord and
  BEtoN compile to single instructions, which makes this several times faster
  than calling a helper per operation. }
procedure nc_sha256_compress(var context : Tnc_sha256_context; data : PByte;
    block_count : PtrUInt);
var
    a_value : LongWord;
    b_value : LongWord;
    c_value : LongWord;
    d_value : LongWord;
    e_value : LongWord;
    f_value : LongWord;
    g_value : LongWord;
    h_value : LongWord;
    index : Integer;
    temp1 : LongWord;
    temp2 : LongWord;
    words : array[0..63] of LongWord;
begin
    while block_count > 0 do
    begin
        for index := 0 to 15 do
        begin
            words[index] := BEtoN(PLongWord(data + index * 4)^);
        end;

        for index := 16 to 63 do
        begin
            words[index] := (RorDWord(words[index - 2], 17) xor
                RorDWord(words[index - 2], 19) xor (words[index - 2] shr 10)) +
                words[index - 7] +
                (RorDWord(words[index - 15], 7) xor
                RorDWord(words[index - 15], 18) xor (words[index - 15] shr 3)) +
                words[index - 16];
        end;

        a_value := context.state[0];
        b_value := context.state[1];
        c_value := context.state[2];
        d_value := context.state[3];
        e_value := context.state[4];
        f_value := context.state[5];
        g_value := context.state[6];
        h_value := context.state[7];

        for index := 0 to 63 do
        begin
            temp1 := h_value + (RorDWord(e_value, 6) xor RorDWord(e_value, 11) xor
                RorDWord(e_value, 25)) +
                (g_value xor (e_value and (f_value xor g_value))) +
                nc_sha256_k[index] + words[index];
            temp2 := (RorDWord(a_value, 2) xor RorDWord(a_value, 13) xor
                RorDWord(a_value, 22)) +
                ((a_value and b_value) or (c_value and (a_value or b_value)));
            h_value := g_value;
            g_value := f_value;
            f_value := e_value;
            e_value := d_value + temp1;
            d_value := c_value;
            c_value := b_value;
            b_value := a_value;
            a_value := temp1 + temp2;
        end;

        Inc(context.state[0], a_value);
        Inc(context.state[1], b_value);
        Inc(context.state[2], c_value);
        Inc(context.state[3], d_value);
        Inc(context.state[4], e_value);
        Inc(context.state[5], f_value);
        Inc(context.state[6], g_value);
        Inc(context.state[7], h_value);
        Inc(data, 64);
        Dec(block_count);
    end;
end;

procedure nc_sha256_init(out context : Tnc_sha256_context);
begin
    context.state[0] := $6a09e667;
    context.state[1] := $bb67ae85;
    context.state[2] := $3c6ef372;
    context.state[3] := $a54ff53a;
    context.state[4] := $510e527f;
    context.state[5] := $9b05688c;
    context.state[6] := $1f83d9ab;
    context.state[7] := $5be0cd19;
    context.buffer_len := 0;
    context.total_len := 0;
    FillChar(context.buffer, SizeOf(context.buffer), 0);
end;

procedure nc_sha256_update(var context : Tnc_sha256_context; data : PByte;
    data_len : PtrUInt);
var
    block_count : PtrUInt;
    copy_len : PtrUInt;
begin
    if data_len = 0 then
    begin
        exit;
    end;

    context.total_len := context.total_len + data_len;

    if context.buffer_len > 0 then
    begin
        copy_len := 64 - PtrUInt(context.buffer_len);

        if copy_len > data_len then
        begin
            copy_len := data_len;
        end;

        Move(data^, context.buffer[context.buffer_len], copy_len);
        Inc(context.buffer_len, copy_len);
        Inc(data, copy_len);
        Dec(data_len, copy_len);

        if context.buffer_len < 64 then
        begin
            exit;
        end;

        nc_sha256_compress(context, @context.buffer[0], 1);
        context.buffer_len := 0;
    end;

    block_count := data_len div 64;

    if block_count > 0 then
    begin
        nc_sha256_compress(context, data, block_count);
        Inc(data, block_count * 64);
        Dec(data_len, block_count * 64);
    end;

    if data_len > 0 then
    begin
        Move(data^, context.buffer[0], data_len);
        context.buffer_len := data_len;
    end;
end;

procedure nc_sha256_final(var context : Tnc_sha256_context;
    out digest : Tnc_sha256_digest);
var
    bit_len : QWord;
    index : Integer;
    length_bytes : array[0..7] of Byte;
    pad : array[0..127] of Byte;
    pad_len : Integer;
begin
    bit_len := context.total_len * 8;

    FillChar(pad, SizeOf(pad), 0);
    pad[0] := $80;

    if (context.buffer_len < 56) then
    begin
        pad_len := 56 - context.buffer_len;
    end
    else
    begin
        pad_len := 120 - context.buffer_len;
    end;

    nc_sha256_update(context, @pad[0], pad_len);

    for index := 0 to 7 do
    begin
        length_bytes[index] := Byte(bit_len shr ((7 - index) * 8));
    end;

    nc_sha256_update(context, @length_bytes[0], 8);

    for index := 0 to 7 do
    begin
        digest[index * 4] := Byte(context.state[index] shr 24);
        digest[index * 4 + 1] := Byte(context.state[index] shr 16);
        digest[index * 4 + 2] := Byte(context.state[index] shr 8);
        digest[index * 4 + 3] := Byte(context.state[index]);
    end;
end;

function nc_digest_to_hex(const digest : Tnc_sha256_digest) : string;
const
    hex_chars = '0123456789abcdef';
var
    index : Integer;
begin
    SetLength(result, 64);

    for index := 0 to 31 do
    begin
        result[index * 2 + 1] := hex_chars[(digest[index] shr 4) + 1];
        result[index * 2 + 2] := hex_chars[(digest[index] and $0f) + 1];
    end;
end;

function nc_sha256_final_hex(const context : Tnc_sha256_context) : string;
var
    digest : Tnc_sha256_digest;
    working : Tnc_sha256_context;
begin
    working := context;
    nc_sha256_final(working, digest);
    result := nc_digest_to_hex(digest);
end;

function nc_sha256_context_to_text(const context : Tnc_sha256_context) : string;
var
    index : Integer;
begin
    result := nc_sha256_context_format + ':';

    for index := 0 to 7 do
    begin
        result := result + LowerCase(IntToHex(context.state[index], 8));
    end;

    result := result + ':' + IntToStr(context.total_len) + ':';

    for index := 0 to context.buffer_len - 1 do
    begin
        result := result + LowerCase(IntToHex(context.buffer[index], 2));
    end;
end;

function nc_sha256_context_from_text(text : string;
    out context : Tnc_sha256_context) : Boolean;
var
    buffer_text : string;
    index : Integer;
    parts : TStringList;
    state_text : string;
    total_len : QWord;
    value : LongInt;
begin
    result := false;
    nc_sha256_init(context);
    parts := TStringList.Create;
    try
        parts.StrictDelimiter := true;
        parts.Delimiter := ':';
        parts.QuoteChar := #0;
        parts.DelimitedText := text;

        if (parts.Count <> 4) or (parts[0] <> nc_sha256_context_format) then
        begin
            exit;
        end;

        state_text := parts[1];
        buffer_text := parts[3];

        if (Length(state_text) <> 64) or
            (not TryStrToQWord(parts[2], total_len)) or
            (Length(buffer_text) <> Integer(total_len mod 64) * 2) then
        begin
            exit;
        end;

        for index := 1 to Length(state_text) do
        begin
            if not (state_text[index] in ['0'..'9', 'a'..'f']) then
            begin
                exit;
            end;
        end;

        for index := 1 to Length(buffer_text) do
        begin
            if not (buffer_text[index] in ['0'..'9', 'a'..'f']) then
            begin
                exit;
            end;
        end;

        for index := 0 to 7 do
        begin
            context.state[index] := LongWord(StrToQWord('$' +
                Copy(state_text, index * 8 + 1, 8)));
        end;

        context.total_len := total_len;
        context.buffer_len := Length(buffer_text) div 2;

        for index := 0 to context.buffer_len - 1 do
        begin
            value := StrToInt('$' + Copy(buffer_text, index * 2 + 1, 2));
            context.buffer[index] := Byte(value);
        end;

        result := true;
    finally
        parts.Free;
    end;
end;

procedure nc_hmac_sha256_init(var context : Tnc_hmac_sha256_context;
    key : string);
var
    index : Integer;
    key_block : Tnc_sha256_block;
    key_digest : Tnc_sha256_digest;
    key_context : Tnc_sha256_context;
    pad : Tnc_sha256_block;
begin
    FillChar(key_block, SizeOf(key_block), 0);

    if Length(key) > SizeOf(key_block) then
    begin
        nc_sha256_init(key_context);
        nc_sha256_update(key_context, PByte(Pointer(key)), Length(key));
        nc_sha256_final(key_context, key_digest);
        Move(key_digest[0], key_block[0], SizeOf(key_digest));
        FillChar(key_digest, SizeOf(key_digest), 0);
    end
    else if Length(key) > 0 then
    begin
        Move(Pointer(key)^, key_block[0], Length(key));
    end;

    for index := 0 to High(pad) do
    begin
        pad[index] := key_block[index] xor $36;
    end;

    nc_sha256_init(context.inner_seed);
    nc_sha256_update(context.inner_seed, @pad[0], SizeOf(pad));

    for index := 0 to High(pad) do
    begin
        pad[index] := key_block[index] xor $5c;
    end;

    nc_sha256_init(context.outer_seed);
    nc_sha256_update(context.outer_seed, @pad[0], SizeOf(pad));
    FillChar(key_block, SizeOf(key_block), 0);
    FillChar(pad, SizeOf(pad), 0);
end;

procedure nc_hmac_sha256_digest(const context : Tnc_hmac_sha256_context;
    data : PByte; data_len : PtrUInt; out digest : Tnc_sha256_digest);
var
    inner_context : Tnc_sha256_context;
    inner_digest : Tnc_sha256_digest;
    outer_context : Tnc_sha256_context;
begin
    inner_context := context.inner_seed;

    if data_len > 0 then
    begin
        nc_sha256_update(inner_context, data, data_len);
    end;

    nc_sha256_final(inner_context, inner_digest);
    outer_context := context.outer_seed;
    nc_sha256_update(outer_context, @inner_digest[0], SizeOf(inner_digest));
    nc_sha256_final(outer_context, digest);
    FillChar(inner_digest, SizeOf(inner_digest), 0);
end;

function nc_hmac_sha256_string(key : string; value : string) : string;
var
    context : Tnc_hmac_sha256_context;
    digest : Tnc_sha256_digest;
    data : PByte;
begin
    nc_hmac_sha256_init(context, key);

    if Length(value) > 0 then
    begin
        data := PByte(Pointer(value));
    end
    else
    begin
        data := nil;
    end;

    nc_hmac_sha256_digest(context, data, Length(value), digest);
    result := nc_digest_to_hex(digest);
    FillChar(digest, SizeOf(digest), 0);
    FillChar(context, SizeOf(context), 0);
end;

function nc_pbkdf2_sha256(password : string; salt : string;
    iterations : Integer) : string;
var
    block_data : RawByteString;
    context : Tnc_hmac_sha256_context;
    digest : Tnc_sha256_digest;
    digest_index : Integer;
    index : Integer;
    round_digest : Tnc_sha256_digest;
begin
    if (iterations < 1) or (iterations > 10000000) then
    begin
        raise ERangeError.Create('PBKDF2 iteration count is out of range.');
    end;

    block_data := RawByteString(salt) + #0#0#0#1;
    nc_hmac_sha256_init(context, password);
    nc_hmac_sha256_digest(context, PByte(Pointer(block_data)),
        Length(block_data), round_digest);
    digest := round_digest;

    for index := 2 to iterations do
    begin
        nc_hmac_sha256_digest(context, @round_digest[0],
            SizeOf(round_digest), round_digest);

        for digest_index := 0 to High(digest) do
        begin
            digest[digest_index] := digest[digest_index] xor
                round_digest[digest_index];
        end;
    end;

    result := nc_digest_to_hex(digest);
    FillChar(round_digest, SizeOf(round_digest), 0);
    FillChar(digest, SizeOf(digest), 0);
    FillChar(context, SizeOf(context), 0);

    if Length(block_data) > 0 then
    begin
        FillChar(Pointer(block_data)^, Length(block_data), 0);
    end;
end;

function nc_is_sha256_hex(value : string) : Boolean;
var
    index : Integer;
begin
    result := Length(value) = 64;

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f', 'A'..'F']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_sha256_string(value : string) : string;
var
    context : Tnc_sha256_context;
begin
    nc_sha256_init(context);

    if (Length(value) > 0) then
    begin
        nc_sha256_update(context, PByte(Pointer(value)), Length(value));
    end;

    result := nc_sha256_final_hex(context);
end;

function nc_sha256_file(file_path : string;
    cancel_query : Tnc_hash_cancel_query) : string;
var
    file_stream : TFileStream;
begin
    file_stream := TFileStream.Create(file_path, fmOpenRead or fmShareDenyWrite);
    try
        result := nc_sha256_stream(file_stream, cancel_query);
    finally
        file_stream.Free;
    end;
end;

function nc_sha256_update_stream(var context : Tnc_sha256_context;
    stream : TStream; count : Int64;
    cancel_query : Tnc_hash_cancel_query) : Int64;
var
    buffer : PByte;
    read_count : LongInt;
    request_count : LongInt;
begin
    result := 0;
    GetMem(buffer, nc_hash_read_buffer_bytes);
    try
        while result < count do
        begin
            if Assigned(cancel_query) and cancel_query() then
            begin
                raise EAbort.Create('Hashing was cancelled.');
            end;

            request_count := nc_hash_read_buffer_bytes;

            if count - result < request_count then
            begin
                request_count := LongInt(count - result);
            end;

            read_count := stream.Read(buffer^, request_count);

            if read_count <= 0 then
            begin
                break;
            end;

            nc_sha256_update(context, buffer, read_count);
            Inc(result, read_count);
        end;
    finally
        FreeMem(buffer);
    end;
end;

function nc_sha256_stream(stream : TStream;
    cancel_query : Tnc_hash_cancel_query) : string;
var
    context : Tnc_sha256_context;
begin
    nc_sha256_init(context);
    stream.Position := 0;
    nc_sha256_update_stream(context, stream, High(Int64), cancel_query);
    result := nc_sha256_final_hex(context);
    stream.Position := 0;
end;

end.
