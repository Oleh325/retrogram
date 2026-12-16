# Retrogram for iOS 6 (native app)

A native UIKit app for iOS 6 (armv7, iPhone 3GS to 5), sideloaded on
jailbroken phones. It talks to a Retrogram server, which does the Telegram
work as it does for the website.

Status: 1.14.0 (the same version as the website), seven languages, a country picker, cache limits, unread chats first, Now playing, QR code login, swipe gestures, folder unread counts, reordering by dragging, winter snow, profile picture galleries, "Forwarded from", selecting messages, a box of several lines with formatting, service messages, big animated emoji, search in a chat, mentions, offline sending, pinned messages, stickers and GIFs, sending photos and videos, chat info, reactions, scheduled messages, drafts, videos, GIFs, voice messages, music and files, folders and the archive, mentions, topics and comments, settings, photos and albums, replies and the message menu, search, the menu, formatted text and links, Join / Mute.

## Building (Linux / WSL)

1. Theos: `git clone --recursive https://github.com/theos/theos.git ~/theos`
2. The Linux iOS toolchain (clang 11, ld64-609):
   `curl -sL https://github.com/L1ghtmann/llvm-project/releases/latest/download/iOSToolchain-x86_64.tar.xz | tar -xJf - -C ~/theos/toolchain/`
3. The iOS 10.3 SDK from https://github.com/theos/sdks into `~/theos/sdks/`
   (the newest with armv7; 9.3's library stubs don't link with this ld64).
4. `python3 tools/patch-sdk.py`: Theos's SDK stubs leave out what only
   32-bit iOS has (`objc_msgSend_stret`, compiler-rt's 64-bit math); this
   adds it back.
5. `export THEOS=~/theos`, then `make ipa FINALPACKAGE=1`
   (`packages/Retrogram.ipa`) or `make package FINALPACKAGE=1` (a .deb).

The code uses ARC (iOS 5+ has it natively) and only APIs iOS 6 has.

## Releases

`.github/workflows/app-release.yml` builds the app on GitHub and publishes
a release with `Retrogram-X.Y.Z.ipa` and the .deb when a tag `app-vX.Y.Z`
is pushed. The version in `Resources/Info.plist` (both keys) and `control`
must match the tag, or the build stops. The release text is that
version's section of `CHANGELOG.md` (add it before tagging). App versions are separate from the
server's.

## Server

The app needs a Retrogram server with the app API (`/api/v1`, server
1.1.3 and later). The login screen asks for the server's address: there
is no default (1.4.4), so run your own (see the main README) or use one
you were given.
