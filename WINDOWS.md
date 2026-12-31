# Aftervox on your iPhone from Windows

This is a source project. The manual build runs Xcode on GitHub. You do not need a local Mac or a virtual machine. Use iOS 17 or newer.

1. Extract this entire ZIP to a new folder. Open GitHub Desktop and use File → Add local repository. Choose the extracted directory containing .github, Aftervox.xcodeproj and Aftervox. If prompted, create a repository in this same directory. Commit all project files, including .github/workflows/iphone.yml, and publish as a private repository. Check the repository root on GitHub to confirm the workflow is present.
2. Check your remaining GitHub Actions allowance and keep paid usage disabled. In GitHub open Actions → Build Aftervox for iPhone → Run workflow. Choose the default branch. Run it once. It does not run automatically on commits.
3. When the run succeeds, download Aftervox-iPhone from Artifacts and extract the ZIP. Inside is Aftervox-unsigned.ipa. If the build fails, open the red step and copy the first compiler error. Never share passwords or signing credentials.
4. For personal testing, an optional third-party tool is Sideloadly from https://sideloadly.io/ . Review its account access requirements before use. Follow its Windows setup guide for iTunes and iCloud. Connect your unlocked iPhone via USB and trust your PC. Select the phone and IPA, use a free Apple Account locally to sign and install, then follow device prompts for developer trust and Developer Mode. Use only your own build. Keep the same account and bundle ID when refreshing. Free signing normally expires after seven days.
5. Test the microphone on your phone. In Hands-free playback, check that normal conversation has no effect. Try Aftervox stop and Aftervox continue. Test the music service and sign-in separately.

GitHub needs no signing secrets. The workflow makes an unsigned device build, not a simulator or App Store release. It has not been run on a Mac yet. The existing README describes backend and audio format requirements.
