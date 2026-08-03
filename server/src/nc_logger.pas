unit nc_logger;

{$mode objfpc}{$H+}

interface

uses
    SyncObjs;

type
    Tnc_logger = class
    private
        f_log_file : string;
        f_lock : TCriticalSection;
        f_current_size : Int64;
        f_max_file_bytes : Int64;
        procedure rotate_files;
        procedure write_line(level : string; message : string);
    public
        constructor create(log_file : string; max_file_bytes : Int64 = 10485760);
        destructor destroy; override;
        procedure info(message : string);
        procedure warn(message : string);
        procedure error(message : string);

        property log_file : string read f_log_file;
    end;

implementation

uses
    Classes,
    SysUtils,
    nc_file_ops;

constructor Tnc_logger.create(log_file : string; max_file_bytes : Int64);
var
    log_dir : string;
    stream : TFileStream;
begin
    inherited Create;
    f_lock := TCriticalSection.Create;
    f_log_file := log_file;
    f_max_file_bytes := max_file_bytes;
    f_current_size := 0;

    if (f_max_file_bytes < 1024) then
    begin
        f_max_file_bytes := 10485760;
    end;

    log_dir := ExtractFileDir(f_log_file);

    if (log_dir <> '') then
    begin
        nc_ensure_directory(log_dir);
    end;

    if (f_log_file <> '') and FileExists(f_log_file) then
    begin
        stream := TFileStream.Create(f_log_file, fmOpenRead or fmShareDenyNone);
        try
            f_current_size := stream.Size;
        finally
            stream.Free;
        end;
    end;
end;

destructor Tnc_logger.destroy;
begin
    f_lock.Free;
    inherited Destroy;
end;

procedure Tnc_logger.rotate_files;
const
    backup_count = 5;
var
    index : Integer;
    source_path : string;
    target_path : string;
begin
    for index := backup_count - 1 downto 1 do
    begin
        source_path := f_log_file + '.' + IntToStr(index);
        target_path := f_log_file + '.' + IntToStr(index + 1);

        if FileExists(target_path) then
        begin
            SysUtils.DeleteFile(target_path);
        end;

        if FileExists(source_path) then
        begin
            SysUtils.RenameFile(source_path, target_path);
        end;
    end;

    if FileExists(f_log_file + '.1') then
    begin
        SysUtils.DeleteFile(f_log_file + '.1');
    end;

    if FileExists(f_log_file) then
    begin
        SysUtils.RenameFile(f_log_file, f_log_file + '.1');
    end;

    f_current_size := 0;
end;

procedure Tnc_logger.write_line(level : string; message : string);
var
    line : string;
    log_handle : TextFile;
begin
    f_lock.Acquire;
    try
        message := StringReplace(message, #13, '\r', [rfReplaceAll]);
        message := StringReplace(message, #10, '\n', [rfReplaceAll]);
        line := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) +
            ' [' + level + '] ' + message;

        try
            WriteLn(line);
        except
        end;

        if (f_log_file = '') then
        begin
            exit;
        end;

        try
            if (f_current_size + Length(line) + Length(LineEnding) > f_max_file_bytes) then
            begin
                rotate_files;
            end;

            AssignFile(log_handle, f_log_file);

            if FileExists(f_log_file) then
            begin
                Append(log_handle);
            end
            else
            begin
                Rewrite(log_handle);
            end;

            try
                WriteLn(log_handle, line);
                Inc(f_current_size, Length(line) + Length(LineEnding));
            finally
                CloseFile(log_handle);
            end;
        except
            on err : Exception do
            begin
                try
                    WriteLn(StdErr, 'Lazync logging failure: ', err.Message);
                except
                end;
            end;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_logger.info(message : string);
begin
    write_line('INFO', message);
end;

procedure Tnc_logger.warn(message : string);
begin
    write_line('WARN', message);
end;

procedure Tnc_logger.error(message : string);
begin
    write_line('ERROR', message);
end;

end.
