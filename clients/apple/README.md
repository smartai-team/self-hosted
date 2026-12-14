# Smart AI Teams for iPhone, iPad and Mac

This SwiftUI project builds the iOS and Mac Catalyst clients. It uses native screens for Cloud. Self-hosted mode opens the workspace in an isolated WebKit view inside the app. Mac desktop control is available only on a Mac. These are source builds. They do not include distribution certificates or a notarized installer.

## Build locally

Open `Smart AI Teams.xcodeproj` in Xcode 26.2 or later. Resolve the pinned Swift packages. Choose the Smart AI Teams scheme and a simulator running iOS 26.2 or later. For a physical device use your own signing team, registered bundle identifier and compatible entitlements. Push notifications and Sign in with Apple require your own provisioning.

For Mac Catalyst use the My Mac destination. Use the local signing configuration for a sandboxed development build. The direct QA configuration is for isolated developer tests of desktop control. Only enable OS permissions for a build you trust.

## Connect

For Cloud, sign in using your Smart AI Teams account. For iOS Google sign-in supply your registered reversed client ID through the SAT_GOOGLE_REVERSED_CLIENT_ID build setting. The callback must match the client registered with the authentication service. Never put a client secret, account password or signing certificate in this project.

For a private server choose **Open self-hosted workspace** on the sign-in screen or in Settings. Enter its HTTPS origin and the owner token you created on that server. The address must contain only the scheme, hostname and optional port. Loopback HTTP works for a development machine. On a phone use a trusted HTTPS address reachable from that device. Only enter a token on the server that issued it.

By default the client keeps the owner token in memory. Remembering a workspace stores it in the device keychain. Disconnect removes the saved token. Cloud and self-hosted credentials are separate.

## Attribution

Swift packages, the embedded browser engine, and the three bundled fonts remain subject to their respective licenses. The font notices are in [Licenses](Licenses). The [repository license](../../LICENSE.md) applies to Smart AI Teams source. No right to impersonate an official release or use its signing identity is granted.

## Voice on sandboxed Macs

WebRTC voice sends and receives UDP packets. Both sandboxed Mac profiles enable incoming and outgoing network connections. The incoming permission applies to the entire process, so review any new listener before shipping. The voice client does not add a listening service. [Apple documents the network permissions for UDP](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.server). The direct build profiles and iOS entitlements are unchanged.
