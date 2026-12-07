# Astra Student — 0.1 Beta

Native SwiftUI iPhone application (iOS 18+), with a dark interface, University schedule, Bucha–Sviatoshyn train links, Google Classroom and display settings. No train notifications.

## Build with GitHub Actions

1. Push this project to the `main` branch of a GitHub repository.
2. Open **Actions → Build IPA (unsigned for Sideloadly)**.
3. Download artifact **AstraStudent-unsigned-IPA**, unpack the artifact ZIP to get `.ipa`.
4. Use Sideloadly to sign and sideload the unsigned IPA with your own Apple ID.

## Known limitations

Third-party sites are not guaranteed ad-free. Google Classroom sign-in may require Safari. No offline timetable or train notifications. Unsigned build not yet tested on an actual iPhone.
