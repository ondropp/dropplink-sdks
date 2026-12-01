#!/usr/bin/env bash
# Builds the signed Maven Central bundle for the Android SDK and opens the upload page.
# Usage: scripts/publish-android.sh   (asks for the GPG passphrase; key id defaults to 2631700B)
set -euo pipefail

KEY_ID="${GPG_KEY_ID:-2631700B}"
cd "$(dirname "$0")/../android"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"

VERSION=$(sed -n 's/^version = "\(.*\)".*/\1/p' dropplink/build.gradle.kts)
echo "Building dropplink-android $VERSION, signed with GPG key $KEY_ID"

read -r -s -p "GPG passphrase: " PASSPHRASE
echo
export ORG_GRADLE_PROJECT_signingKey="$(gpg --batch --pinentry-mode loopback --passphrase "$PASSPHRASE" \
  --armor --export-secret-keys "$KEY_ID")"
export ORG_GRADLE_PROJECT_signingPassword="$PASSPHRASE"
unset PASSPHRASE
[ -n "$ORG_GRADLE_PROJECT_signingKey" ] || { echo "Couldn't export GPG key $KEY_ID (wrong passphrase?)"; exit 1; }

rm -rf dropplink/build/staging-repo
./gradlew -q :dropplink:publishReleasePublicationToStagingRepository
unset ORG_GRADLE_PROJECT_signingKey ORG_GRADLE_PROJECT_signingPassword

DIR="dropplink/build/staging-repo/app/ondropp/dropplink-android/$VERSION"
SIGNED=$(ls "$DIR"/*.asc 2>/dev/null | wc -l | tr -d ' ')
[ "$SIGNED" -ge 5 ] || { echo "Only $SIGNED signed files in $DIR, expected 5. Not zipping."; exit 1; }

ZIP="$PWD/dropplink/build/dropplink-android-$VERSION.zip"
rm -f "$ZIP"
(cd dropplink/build/staging-repo && zip -q -r "$ZIP" app -x "*maven-metadata*")

echo
echo "Ready: $ZIP"
echo "In the page that opens: Publish Component -> upload that zip -> wait for VALIDATED -> Publish."
open -R "$ZIP"
open "https://central.sonatype.com/publishing"
