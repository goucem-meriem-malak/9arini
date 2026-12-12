# Changelog

## 1.0.0 - 2026-11-20
- First complete build: accounts (email and Google), roles (student, parent, tutor), tutor discovery with filters, classes with join requests, class spaces (announcements, assignments, documents, polls, lists, comments, reactions), reviews, push notifications, light and dark themes, Arabic / French / English with RTL, in-app Terms and Privacy, data export and account deletion.
- Runs entirely on free plans: Firebase Spark (Auth, Firestore, Cloud Messaging) and Supabase Free (one Edge Function and private file storage). No Cloud Functions and no Firebase Storage, because both need the paid Blaze plan.
- Nothing was executed yet (see docs/SECURITY_CHECKLIST.md).
