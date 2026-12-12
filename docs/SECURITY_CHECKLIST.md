# Security checklist

Verified = checked by reading or scanning the files. Not verified = written but never executed.

| Item | Status |
| --- | --- |
| No secrets, keys or private files in the project files (grep scan of the ZIP contents) | Verified (static scan) |
| `.gitignore` covers env files, Firebase config, `secrets/`, `config.json`, signing files, build output | Verified (static read) |
| Support email and API address are not hard-coded (they come from `config.json` at build time) | Verified (static scan) |
| Firebase service account kept only as a Supabase secret and in git-ignored `secrets/` | Verified (by design, static read) |
| Permissions enforced in Firestore rules and in the Edge Function, not in the app | Verified (by design, static read) |
| Edge Function checks the Firebase ID token (signature, issuer, audience), verified email, then class ownership or membership | Not verified (written, never run) |
| Files are private; links last 5 minutes; no public bucket policy | Not verified (never run) |
| Rules tests (user A cannot read B, no self role change, no self approval or seat change, no review without membership, no posts by students, full-class join refused, reactions only for members) | Not verified (written, not run) |
| Server-side validation of lengths, types and enums in rules | Not verified (not run) |
| Roles cannot be changed by the user; no admin role exists | Not verified (rules test written, not run) |
| Auth through Firebase Auth (email, Google); no custom crypto | Not verified (not run) |
| Email verification required for writes beyond the profile | Not verified (not run) |
| Password reset does not reveal whether an email exists | Not verified (not run) |
| Rate limiting beyond Firebase and Supabase defaults | Not applicable for v1 (limits listed in DOCUMENTATION) |
| Sensitive tokens in secure storage | Not applicable (Firebase Auth manages sessions) |
| HTTPS only | Not verified (Firebase and Supabase default, not run) |
| Release build shrinking and obfuscation | Not verified (steps in SETUP, not run) |
| No test accounts or backdoors in code | Verified (static read) |
| Account deletion and data export (on the phone) | Not verified (not run) |
| Terms and Privacy accepted at sign-up, version and time stored, re-asked on change | Not verified (not run) |
| Dependency audit and pinned versions | Not verified (`flutter pub outdated` not run; commit `pubspec.lock` after the first `flutter pub get`) |
| Backups and restore | Not applicable (free plans have none; exports are not backups) |
| Legal texts reviewed by a lawyer | Outstanding |
