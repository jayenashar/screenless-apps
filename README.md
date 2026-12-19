# Screenless for iOS

The iOS app for Screenless: a Capacitor shell that loads https://screenless.jayenashar.org and supplies the native side of the plugins the site calls. No web code lives here. The site is built and deployed from its own repository, so a site deploy reaches the installed app without a new build.

## What the shell provides

- `capacitor.config.json` points `server.url` at the site. `www/index.html` is an empty page that exists only because Capacitor requires a `webDir`.
- `@capacitor/haptics`, `@capacitor-community/bluetooth-le` and `cordova-plugin-ble-peripheral` come from npm and are wired in by `npx cap sync ios`.
- `ImageLabeler`, `SpeechRecognizer` and `SpeechSynthesizer` are app-local Swift plugins in `ios/App/App`. `npx cap sync` only finds plugins in `node_modules`, so `MainViewController` registers these three, and `Main.storyboard` uses it as the bridge view controller. Their JS names must match `src/utils/nativePlugins.ts` in the web app.

## Building for TestFlight

Run the **TestFlight** workflow from the Actions tab (Run workflow). It archives on a macOS runner, signs with Xcode's automatic signing and uploads the build. The build number is the workflow's run number.

The workflow expects these repository secrets:

- `APP_STORE_CONNECT_KEY_ID`
- `APP_STORE_CONNECT_ISSUER_ID`
- `APP_STORE_CONNECT_PRIVATE_KEY`: the full text of the App Store Connect API key's `.p8` file (kept locally at `~/.AuthKey_6YRLNXX527.p8`).

## Local setup on a Mac

```bash
npm ci
npx cap sync ios
open ios/App/App.xcodeproj
```

The bundle ID is `app.web.screen-less`. Capacitor's CLI rejects a dash in `appId` only when a platform is added, so `ios/` was generated with a dash-free ID and the bundle ID set in the Xcode project afterwards. `npx cap sync` does not touch it.
