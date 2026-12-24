# Contributing to MuneotOS (`warsaw-coloros-port`)

Thank you for helping improve MuneotOS for Redmi K90 Ultra (`warsaw`).

## Reporting Bugs

Please open an issue using the [Bug Report template](./.github/ISSUE_TEMPLATE/bug_report.md) and include:

1. **Device & variant** (e.g., Redmi K90 Ultra `warsaw`, RAM/storage).
2. **Base firmware version** (e.g., HyperOS 4 `OS4.0.8.0.XHPCNXM`).
3. **MuneotOS version** (e.g., `v2.0.0`).
4. **Flashing method** (`Windows-Flash.bat` mode `Y` / `N`, or Recovery `FIRST.zip` / `UPDATE.zip`).
5. **Clear description, reproduction steps, expected vs. actual behavior**.
6. **Relevant logs** (`logcat`, `dmesg`, or `MuneotLog` output). Please **redact personal information** (IMEI, phone numbers, accounts, Wi-Fi SSIDs/passwords, tokens) before uploading.

## Submitting Pull Requests

1. **Open an issue first** for non-trivial changes so we can align on the root cause and approach.
2. **Describe clearly** in the PR:
   - Which files were modified and why.
   - How you verified the change (build check, `secilc`/EROFS check, smali diff, etc.).
   - Actual **on-device test results** on `warsaw`.
3. **Follow existing style:** Match the Shell, Python, C/C++, Java, and Markdown conventions already used in the repository. Keep changes minimal and focused.

## Changes Not Accepted

- Anything that **relocks the Bootloader** or encourages relocking.
- Changes that bypass system security checks, disable `SELinux` globally instead of writing scoped policies, or strip flashing safety warnings.
- Proprietary firmware blobs (`.img`, `.zst`, closed-source `.apk`/`.jar`/`.so`), ROM packages, or signing keys (`.jks`/`.keystore`).
