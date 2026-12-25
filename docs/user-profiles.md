# User profiles

A user profile is what your app knows about a logged-in user: name, gender, birth year, city, language and
your own custom fields (say, `tier` or `favourite_category`). Dropplink uses it for three things:

- **Demographics:** your users, buyers and revenue by gender, age band, city and language, for the whole
  app or for one campaign, creator or link.
- **Targeting:** send a push (and, later, email or WhatsApp) to, say, women aged 25–34 in Pune whose tier is
  `gold`.
- **Personalised messages:** `Hi {{user.first_name | default: "there"}}` in a notification.

Profiles are off until you turn them on, and the data and the consent behind it are yours.

## Your responsibility

You are the controller of your users' profile data (see [privacy.md → Roles](./privacy.md#roles)); Dropplink
processes it on your behalf. Before you send profiles:

1. **Turn user profiles on** for the app in the Dropplink dashboard (App settings → User profiles). Turning it
   on records that you accept responsibility for the data and its consent, with the date. Until then the
   server ignores profiles (with a `profiles_off` warning in the response).
2. **Ask your users.** Tell them what you collect and why, in your privacy notice, and get their consent where
   the law needs it (India's DPDP Act, GDPR and others). `consentVersion` is required on every profile: it
   names the consent text the user agreed to, so you can prove later what they saw.
3. **No children.** Don't send profiles of users under 18. A birth year that makes the user under 18 is
   dropped by the server (`profile_minor` warning).
4. **No sensitive data.** Never put health, religion, caste, sexuality, political views, biometric data, ID
   numbers (Aadhaar, PAN, passport) or bank and card numbers in a profile. Custom fields whose names look
   like these are dropped (`profile_sensitive_key` warning), but the check is by name only: what you send is
   your responsibility.
5. **Let users withdraw.** When a user withdraws consent, call `clearProfile()` (or send `"profile": null` from
   your server). Deleting the user (`deleteUser`) removes the profile with everything else.
6. **Declare it** in your store listings: name → *Personal info → Name* (Play) / *Contact Info → Name*
   (App Store); gender, birth year, city, language and custom fields → *Personal info → Other info* / *Other
   Data*. See [store-disclosures.md](./store-disclosures.md).

## What Dropplink does with it

- The name is encrypted when stored and only ever shown masked (`P•••`) in the dashboard and the API. It is
  decrypted only to fill `{{user.name}}` / `{{user.first_name}}` in a message as it goes out, and never stored
  with the message.
- Only the birth year is kept, never a date of birth. Reports show age bands (18–24, 25–34, 35–44, 45–54, 55+).
- In demographics, any group with fewer than 10 people is hidden, so a chart can't single anyone out.
- One brand's profiles are never shared with or combined with another brand's.

## Sending a profile

Call it after `identify`, whenever you learn something new. Only the fields you set are sent and merged with
what Dropplink already has; remove a field to clear it.

Kotlin:

```kotlin
Dropplink.setProfile(
    DropplinkProfile.Builder(consentVersion = "2026-12-01")
        .name(user.name).gender(DropplinkProfile.Gender.FEMALE).birthYear(1994)
        .city("Pune").language("hi").custom("tier", "gold")
        .build()
)
Dropplink.clearProfile() // the user withdrew consent
```

Swift:

```swift
Dropplink.setProfile(DropplinkProfile(consentVersion: "2026-12-01", name: user.name, gender: .female,
                                      birthYear: 1994, city: "Pune", language: "hi", custom: ["tier": .text("gold")]))
Dropplink.clearProfile()
```

Dart:

```dart
await Dropplink.setProfile(const DropplinkProfile(
  consentVersion: '2026-12-01', name: 'Priya Sharma', gender: DropplinkGender.female,
  birthYear: 1994, city: 'Pune', language: 'hi', custom: {'tier': 'gold'},
));
await Dropplink.clearProfile();
```

TypeScript (React Native):

```ts
Dropplink.setProfile({ consentVersion: '2026-12-01', name: 'Priya Sharma', gender: 'female', birthYear: 1994,
  city: 'Pune', language: 'hi', custom: { tier: 'gold', old_field: null } }); // null removes a field
Dropplink.clearProfile();
```

From your server, send `profile` with `PUT /v1/s2s/contacts/:userId` (or in bulk with `POST /v1/s2s/contacts/batch`):

```json
{ "profile": { "name": "Priya Sharma", "gender": "female", "birthYear": 1994, "city": "Pune",
               "language": "hi", "custom": { "tier": "gold" }, "consentVersion": "2026-12-01" } }
```

## Fields

| Field | Values |
| --- | --- |
| `consentVersion` | Required. 1–64 characters, e.g. `2026-12-01`. |
| `name` | 1–100 characters. |
| `gender` | `female`, `male`, `non_binary`, `other`, `prefer_not_to_say`. |
| `birthYear` | A year; under 18 is dropped. |
| `city` | 1–80 characters. |
| `language` | ISO 639 code, e.g. `hi`, `en`, `ta`. |
| `custom` | Up to 30 per user. Keys: lower-case snake_case, up to 40 characters. Values: text up to 256 characters, numbers or booleans. |

The SDKs leave out a field that breaks these rules, with a debug log, and drop the whole call when
`consentVersion` is missing. Profiles share the contact queue: they wait offline and are sent with the next
contact update.
