# Computer use in the Smart AI Teams Mac app

The Catalyst chat owns the user interface and workspace authorization. Xcode embeds the AppKit window capture and reviewed-click implementation in the same app. The iOS build skips the embedded module.

For local development, build the Mac Catalyst destination with `MacSigning/Local.xcconfig`, `SAT_MAC_ENTITLEMENTS=MacSigning/Direct.entitlements`, and `ENABLE_APP_SANDBOX=NO`. Sign the embedded code and host with the same development identity when testing macOS privacy permissions. Use `MacSigning/Direct.xcconfig` for a direct-download release with the team's Developer ID Application certificate, matching capability profile and notarization.

In Cloud, choose **Use this Mac** in an agent chat. In a connected self-hosted workspace, use the same control below the workspace. Describe the task and choose **Run on this Mac**. The app matches visible windows locally by app and title. It can open supported system apps by name. If the target is unclear, the planner can choose from open app names, and the user resolves remaining ambiguity. The app can scroll and operate recognized navigation buttons in trusted system toolbars. A different click requires a marked-point approval. Stop the task from the panel or the Mac menu bar. A run is limited to eight navigation steps and five minutes.

Mail reply tasks use a fixed AppleScript to read a single selected message from the chosen Mail viewer and save a reply draft. The script rechecks the selected message before writing. TextEdit accepts generated text in an empty, unsaved document. Task and message content are passed as Apple event data. The Mac never evaluates model-authored scripts.

The hosted route accepts a signed-in tenant request and records normal workspace model usage. It requests model output with storage disabled and no tools. The self-hosted planner uses the workspace's provider. Recognized text and optional window images are transient, and the client drops a pending click review after 90 seconds. Cloud appends the outcome to the original chat; self-hosting saves a completed chat result in Recent runs. A self-hosted server must include the Mac result endpoint to save it.

To qualify a release, install the signed app on a clean Mac, open a disposable target window, and complete the flow in both workspaces. Check permission denial, cancellation, a changed target, and a successful locally approved click. Verify the Cloud result still appears after reopening the chat.
