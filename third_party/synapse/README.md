# Ararat Synapse

This directory vendors the Synapse TCP/IP library used by Lazync's Windows client HTTP adapter.

Source:

- Project page: https://sourceforge.net/projects/synalist/
- Source tree: https://sourceforge.net/p/synalist/code/HEAD/tree/trunk/

Vendored snapshot:

- SourceForge `synalist` trunk, revision shown by SourceForge as r278 at the time this dependency was added.

Local hardening:

- Caller-owned upload streams are preserved when the HTTP response buffer is
  cleared, allowing read-only file streams to be uploaded directly.
- The OpenSSL 3 client context requires TLS 1.2 or newer while retaining TLS
  1.3 negotiation.
- The OpenSSL 3 plugin treats failure to configure `SSL_set1_host` as a fatal
  connection error so certificate identity verification cannot silently lose
  its expected host/IP.

License:

- Synapse source files include a BSD-style license header from Lukas Gebauer / contributors.
