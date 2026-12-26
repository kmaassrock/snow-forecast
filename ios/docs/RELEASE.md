# First TestFlight build

What the owner has to do once, then for each build. The upload runs on GitHub (`.github/workflows/ios.yml`), so no Mac is needed.

## 1. Settle these before anyone outside gets a build

- [ ] **Rights.** `snow-forecast` has no LICENSE file. Confirm you may ship its data, logic and icon.
- [ ] **Open-Meteo.** The free service is for non-commercial use. A paid app, or one with ads, needs their paid plan.
- [ ] **OSRM, Nominatim, RainViewer, ntfy, OpenStreetMap.** Read their current terms for the number of users you expect. The public OSRM and Nominatim servers are shared and have usage limits.
- [ ] **Webcams.** Each camera host sets its own rules and none were checked. Review them, or leave cams out of a public release.
- [ ] **Hosted data.** Upcoming, alerts and the widget read `SITE_URL/data/*.json`. If that site stops updating, they stop too. Point `SITE_URL` at a copy you control, or accept the risk.

## 2. Apple setup

You need a paid Apple Developer Program membership.

- [ ] Choose a bundle ID, such as `com.yourname.snowforecast`. **It can't change after the first upload**, and the App Group ID follows it.
- [ ] At developer.apple.com > Certificates, Identifiers & Profiles > Identifiers, create:

| Kind | ID | Capability |
|---|---|---|
| App Group | `group.<BUNDLE_ID>` | |
| App ID | `<BUNDLE_ID>` | App Groups, with the group above selected |
| App ID | `<BUNDLE_ID>.widget` | App Groups, with the group above selected |

Without the group on **both** App IDs, the app and widget can't share the saved forecast.

- [ ] In App Store Connect > Apps, create a new iOS app with `<BUNDLE_ID>`.
- [ ] In App Store Connect > Users and Access > Integrations, create a team API key with the **Admin** role, which lets the build sign with a cloud-managed certificate. Download the `.p8` file; Apple offers it only once.

## 3. `Config.xcconfig`

```
APP_DISPLAY_NAME = Snow Forecast
BUNDLE_ID = com.yourname.snowforecast
DEVELOPMENT_TEAM = ABCDE12345
SITE_URL = https:/$()/your.site/snow-forecast/
```

- Keep `https:/$()/` as it is. A plain `//` starts a comment.
- `SITE_URL` ends with a slash.
- Leave `APP_GROUP` alone; it is built from `BUNDLE_ID`.
- Raise `MARKETING_VERSION` for each App Store version. The build number is the workflow's run number.

Run `xcodegen generate` after changing `project.yml`. Commit anything it changes in `Support/`, because CI fails on a difference there.

## 4. Privacy

- [ ] **`privacy.html` on the site.** The app links to it, and it still describes the old app. It should say that:
  - favorites, settings, alert rules, the ski day log and saved forecasts stay on the phone;
  - Nearby sorts by location on the phone;
  - drive times send a location rounded to about 1 km to OSRM. A typed town or ZIP code goes to Open-Meteo;
  - Save to Photos only adds pictures and can't read the library;
  - forecasts and pictures load straight from the listed services, which see the phone's IP address.
- [ ] **App Store Connect > App Privacy.** Match `Support/App/PrivacyInfo.xcprivacy`: collects **Coarse Location**, for **App Functionality**, **not linked** to the user, **not used for tracking**. Nothing else. Recheck this if a service is added.
- [ ] Encryption questions are already answered by `ITSAppUsesNonExemptEncryption = false` in the app.

## 5. GitHub secrets

Repository > Settings > Secrets and variables > Actions:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | Team ID, from developer.apple.com > Membership details |
| `ASC_KEY_ID` | Key ID of the API key |
| `ASC_ISSUER_ID` | Issuer ID, on the same page |
| `ASC_KEY_P8` | The whole text of the `.p8` file, including the BEGIN and END lines |

Never commit the `.p8` file. The workflow writes it to a temporary folder and deletes it, even when a step fails.

## 6. Send a build

1. Push, and wait for the **check** job to pass.
2. Actions > **iPhone app** > Run workflow, tick **Upload to TestFlight**, run.
3. Processing in App Store Connect usually takes some minutes. Then add yourself under TestFlight > Internal Testing.
4. External testers need Beta App Review: a description, a contact and the privacy policy address.

From a Mac instead: put your Team ID in a copy of `ExportOptions.plist`, sign in to Xcode, then

```bash
xcodegen generate
xcodebuild archive -project SnowForecast.xcodeproj -scheme SnowForecast -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/SnowForecast.xcarchive \
  CURRENT_PROJECT_VERSION=<higher than the last upload> -allowProvisioningUpdates
xcodebuild -exportArchive -archivePath build/SnowForecast.xcarchive -exportPath build/export \
  -exportOptionsPlist <your copy> -allowProvisioningUpdates
```

## 7. Try on a real iPhone

The simulator can't show these.

- [ ] Add an alert. iOS asks about notifications then, and not at launch.
- [ ] **Check now** gives one of its five answers. A tapped alert opens the right mountain, also when the app was closed.
- [ ] Leave the app alone for a day with a 1" rule on a snowy mountain. iOS decides when background checks run.
- [ ] Add the Small and Medium widgets, change the mountain in Edit Widget, and tap through to the app.
- [ ] After opening the app, the widget and the app agree on the next 7 days. If they don't, check the App Group.
- [ ] Share a picture to Messages, and save one to Photos. Try it again with Photos access refused.
- [ ] Run it once on iOS 17, the oldest version supported.

## If the upload fails

| Message | Usual cause |
|---|---|
| Missing repository secrets | Step 5 |
| No profiles for … / App Group not available | An App ID or the group is missing (step 2) |
| Cloud signing permission error | The API key isn't Admin |
| Maximum number of certificates | Each run can create a development certificate. Revoke old ones "Created via API" at developer.apple.com |
| Bundle version already used | Someone uploaded a higher number by hand. Re-run the workflow until its number is higher, or raise `MARKETING_VERSION` |
