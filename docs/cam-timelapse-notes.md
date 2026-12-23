# Cam timelapse notes (checked 2026-12-18)

Which camera hosts in `cams.js` keep their own timelapse, replay or archive that we can link to,
and what their terms say about linking and showing their pictures. The app only shows each
provider's own live picture and links out to the provider's pages. It never saves, copies,
proxies or archives a picture.

| Provider | Timelapse link the app uses | Source | Terms note |
|---|---|---|---|
| Brown Rice | `https://player.brownrice.com/embed/<id>/timelapse/yesterday` (yesterday's timelapse, made every night) | [Brown Rice timelapse page](https://hosting.brownrice.com/pop_timelapse) says "each night, each week, and each month our servers create a 30FPS timelapse video", "free and by default", and shows `player.brownrice.com/embed/stowevillage2/timelapse/yesterday`. [Brown Rice blog](https://blog.brownrice.com/high-frame-rate-time-lapse-videos/) shows `.../timelapse/24hr`, which needs the owner's optional Super Timelapse, so the app doesn't use it. | [Terms of service](https://hosting.brownrice.com/pop_tos) are about the camera owner's account. Nothing on third parties linking to the player. Owners can turn on an "embed lock" for their stream. |
| Roundshot | The camera's own Roundshot page: `https://aspen.roundshot.com/aspen/` (cam 91), `/highlands/` (89), `/buttermilk/` (87), `/snowmass` (88) | [Roundshot Livecam CMS tutorial](https://www.roundshot.com/public/upload/assets/2768/Roundshot_Livecam_CMS_Tutorial.pdf?fp=1) says each Livecam page has an archive (and a "best shots" gallery). Page addresses come from the Aspen Snowmass cam pages; each Roundshot page names its cam number in its own preview image (`/cams/91` etc.). | The tutorial says owners pick whether pictures are shared with partners (weather sites, apps), and that direct picture links "can still be seen in your own website source code and cannot be protected". Linking to the owner's public page is what the page is for. |
| Roundshot (Snowbird Hidden Peak) | none found | Snowbird's cam page shows only the picture; no public Roundshot page found for that cam. | Same as above. |
| HDRelay (Arapahoe Basin snow stake) | A-Basin's own cam page, `https://www.arapahoebasin.com/mountain-cams/` | The resort's page titles that player "Snow Stake Time Lapse". No HDRelay page or URL pattern for a timelapse was found. | No public HDRelay terms found. |
| HDRelay (all other cams) | none found | No HDRelay docs found; the `watch.hdrelay.io` player address on resort pages couldn't be read. | No public terms found. |
| ipcamlive | none found as its own link | [ipcamlive time-lapse hub](https://ipcamlive.com/timelapse-hub) and [FAQ](https://ipcamlive.com/faqs): the timelapse is a button inside the player (on by default when the owner uses the timelapse feature). No separate address. The app's "Watch live" link already opens that player, so where the owner has it on, the timelapse is one tap away there. | FAQ: every camera has a public page anyone with the link can view; owners can turn that off. Snapshot address is documented for use "as a preview". |
| YouTube live | none (no separate link) | [YouTube Help: DVR on live streams](https://support.google.com/youtube/answer/9296823?hl=en): when the streamer turns DVR on, viewers can rewind; may be limited on streams over 12 hours. The "Watch live" link opens the stream on YouTube. | [Developer policies](https://developers.google.com/youtube/terms/developer-policies) are for apps using YouTube's API: don't alter content, make clear YouTube is the source, don't keep API data over 30 days. The app only shows YouTube's own thumbnail and links to youtube.com. |
| Ozolio | none found | [Ozolio help: Timelapse Recorder](https://support.ozolio.com/hc/en-us/articles/115002628251-How-to-add-and-configure-Timelapse-Recorder) and [embed code](https://support.ozolio.com/hc/en-us/articles/360057371732-How-to-manage-embed-code): owners can record timelapses and allow DVR rewind inside the player, but no public address for a camera's timelapse is documented. | Embedding is set up per site by the owner. |
| Prism | none found | Powder Mountain's page shows Prism pictures only; no Prism timelapse page found. | No public terms found. |
| Plain pictures (resort-hosted stills) | none | Resort-hosted pictures with no player. | The resort's own webcam page (already linked) is the place to go. |

## Not done, on purpose

- No picture is downloaded, saved, cached on purpose, proxied or stitched into our own timelapse.
  Building our own would mean storing pictures, which needs each resort's and provider's okay first.
- Brown Rice timelapse links aren't checked camera by camera (the sandbox can't reach
  `player.brownrice.com`). The default nightly timelapse should exist for every Brown Rice camera,
  but an owner could have turned timelapses off, and what the link shows then is unknown.
