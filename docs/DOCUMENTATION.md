# Documentation

## Architecture (free plans only)

- `lib/core`: theme tokens (one file), localization (one file), shared widgets, validators, error messages.
- `lib/data`: models, one `Repo` class for Firestore access, `Api` (calls to the Edge Function), Riverpod providers, push registration, discover query controller.
- `lib/features`: one folder per area (auth, discover, classes, class_space, tutor, notifications, profile, legal, splash, shell).
- Firebase Spark: Auth (email, Google), Firestore, Cloud Messaging. Permissions live in `firestore.rules`.
- Supabase Free: `supabase/functions/api` (Deno) and a private storage bucket. The function checks the caller's Firebase ID token against Google's public keys, then checks class ownership or membership by reading Firestore with a service account (kept as a Supabase secret). It sends push messages, gives 5-minute download links and one-time upload links for class documents, and deletes files.
- No Cloud Functions and no Firebase Storage (both need the paid Blaze plan).

## Data model (Firestore)

| Path | Main fields | Written by |
| --- | --- | --- |
| `users/{uid}` | name, role, locale, ageConfirmed, termsVersion, termsAcceptedAt | owner (role is immutable) |
| `users/{uid}/children/{id}` | name, level | owner |
| `users/{uid}/tokens/{token}` | platform | owner |
| `users/{uid}/blocks/{uid2}` | name | owner |
| `tutors/{uid}` | name, bio, subjects, wilaya, years | owner |
| `tutors/{uid}/reviews/{reviewerUid}` | rating, text, classId, authorName | approved student of that tutor |
| `classes/{id}` | tutorId, title, subject, level, price, priceUnit, wilaya, commune, mode, schedule, capacity, status, memberCount | tutor |
| `classes/{id}/private/info` | onlineLink | tutor; read by tutor and approved members |
| `classes/{id}/members/{uid}` | name, role, childName, status, classId, classTitle, tutorId | member creates `pending`; tutor sets `approved` or `rejected` |
| `classes/{id}/posts/{id}` | type, title, body, commentsEnabled, dueAt, fileName, filePath (Supabase path), options, listItems | tutor |
| `.../posts/{id}/reactions/{uid}`, `votes/{uid}` | emoji / options | the member (class members can read them to compute totals) |
| `.../posts/{id}/comments/{id}` | authorId, authorName, text | member or tutor, if comments are on |
| `reports/{id}` | reporterId, targetPath, reason | any verified user, write-only |

Files: Supabase bucket `class-files`, path `{classId}/{postId}/{file}`, private, no public policies.

Personal data: email (Firebase Auth), name, role, language, child first name and level, push token, class activity. Users export and delete everything in Settings (done on the phone; the login is deleted last after a fresh sign-in).

## Counters and notifications without a server

- Rating average and count: computed with a Firestore aggregate query when a tutor page opens.
- Reactions, poll results: computed on the phone from the reactions and votes documents (class members can read them).
- Seat count (`memberCount`): kept by the tutor's phone (raised on approve, lowered on remove, recounted when the tutor opens the class space or members screen). Students who leave are noticed at the next recount.
- Pending requests badge: count query.
- Notifications tab: built from your memberships and the latest posts of your classes, plus pending requests for tutors. Nothing is stored. "Unread" is anything newer than the time you last pressed "Mark all read" (kept on the phone).
- Push: after an action, the app calls the Edge Function, which sends the push to the right people.

## Permission matrix

| Action | Anonymous | Student / parent | Member (approved) | Tutor of the class | Other tutor |
| --- | --- | --- | --- | --- | --- |
| Read own profile | no | yes | yes | yes | yes |
| Read others' profile | no | no | no | no | no |
| Read tutor profile, classes, reviews | no | yes | yes | yes | yes |
| Request to join an open class | no | yes (verified email) | n/a | no | no |
| Approve or reject requests | no | no | no | yes | no |
| Read posts, online link, files | no | no | yes | yes | no |
| Create or delete posts | no | no | no | yes | no |
| React, vote | no | no | yes | yes | no |
| Comment | no | no | yes, if comments are on | yes | no |
| Review the tutor | no | no | yes (approved in that tutor's class) | no | no |
| Create a class | no | no | no | tutor role only | tutor role only |
| Change own role | no | no | no | no | no |

## Decisions

- Wilaya picker plus free-text commune instead of GPS: less personal data, no location permission.
- No private messages in v1: smaller moderation surface.
- Discover applies one server filter (wilaya, then level, then subject) and the rest on the phone, to keep Firestore indexes few and reads low.
- All files go through the Edge Function, so Supabase needs no user accounts or policies and the service keys never reach the app.
- No payments. The subscription is not built.
- App Check is activated in the app but must not be enforced for APKs outside Google Play.

## Known limits

- Seat limit: rules compare against `memberCount`, which is kept by the tutor's phone, so it can lag. A tutor cannot approve past the limit from the app.
- Anyone who is an approved tutor can call the notify action for their own class only within 10 minutes of a post; there is no other rate limit.
- A rejected request is final for that class. A parent has one membership per class (one child name).
- Search is on the phone over loaded pages, so very large catalogs need a search service later.
- Free-tier ceilings: Firestore 50K reads and 20K writes per day for the whole project. A busy launch can hit them; the app then shows errors until the next day. Supabase pauses an unused project after a week; push and files stop until restored.
- The upload to Supabase (plain PUT to a signed link) and the Edge Function were written from the docs and never run.
- The launch screen hands off with a fade, not a circular reveal; no shared-element (hero) transitions.
- Offline: Firestore cache shows saved data with an "offline" chip; there is no custom sync.
- Package versions were chosen from memory and may need `flutter pub upgrade`.
