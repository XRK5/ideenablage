# Security policy

## Supported versions

Only the [latest release](https://github.com/XRK5/ideenablage/releases/latest) gets fixes.

## Report a vulnerability

Please do **not** open a public issue. Report it privately here:
<https://github.com/XRK5/ideenablage/security/advisories/new>

Include what is affected (for example sync, encryption, backup), how to reproduce it and which version you use.
You will get an answer as soon as possible. This is a small private project, so please allow some time for a fix.

## Scope

The app has no server and no accounts. Data stays on your devices and in your own Dropbox.
With encryption on, files in Dropbox are encrypted with a key derived from your password (Argon2id);
the local copy on your devices is not encrypted.
