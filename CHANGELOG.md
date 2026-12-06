# Changelog

## v3 (2026-12)
- One script with a table updates many records, replacing one script per interface with hard-coded record IDs.
- Records are looked up by name and type, and created if missing.
- Router files live in `CFDDNS/`: the token in `token.txt`, run history in `history.log`.
- A records skip private and CGNAT addresses by default; A and AAAA for the same name no longer interfere.
- No API call when the IP is unchanged, with a periodic forced re-check; run lock and automatic retry.
- Fixed a RouterOS syntax error caused by `"$var:"` inside strings.
- README and script comments in English, Simplified/Traditional Chinese, Japanese, Hindi, Spanish, Arabic and French.
