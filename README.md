# mac-cam

Turn a Mac that is always on into a camera you can open from your phone's
browser. No app on the phone.

- The camera runs only while someone is watching, so the camera light is off
  the rest of the time.
- Nothing is opened on your router. The Mac makes an outbound Cloudflare
  Tunnel, and Cloudflare Access puts a login in front of the page.
- Video is HLS, which iPhone Safari and Android Chrome play natively. Expect
  a delay of a few seconds.

```
camera -> ffmpeg -> MediaMTX (127.0.0.1:8888) -> cloudflared -> https://cam.example.com/cam/
          (on demand)                              (login by Cloudflare Access)
```

## Install

```bash
brew install mediamtx ffmpeg cloudflared
```

```bash
bin/install.sh
```

Open <http://127.0.0.1:8888/cam/> on the Mac. The first time, macOS may ask
for camera access: click Allow.

To pick another camera or size, copy `config.env.example` to `config.env`
and edit it. List camera names with:

```bash
ffmpeg -f avfoundation -list_devices true -i ""
```

## Outside access

You need a domain managed in Cloudflare (the free plan is enough).

1. In the Cloudflare dashboard, open Zero Trust > Access > Applications and
   add a self-hosted application for the hostname you will use, for example
   `cam.example.com`. Add one policy: Allow, Emails, your own address.
   Do this first, so the page is never public.
2. Run:

   ```bash
   bin/tunnel-setup.sh cam.example.com
   ```

   It signs in to Cloudflare in the browser, creates the tunnel, points the
   hostname at it and keeps it running.
3. On the phone, open `https://cam.example.com/cam/`, sign in once, then use
   "Add to Home Screen".

## Keeping it up

- Both services are LaunchAgents: they start when the user logs in and
  restart if they crash. After a reboot someone has to log in once (or turn
  on automatic login, which needs FileVault off).
- The Mac must not sleep: System Settings > Battery > Options > "Prevent
  automatic sleeping on power adapter when the display is off".
- A MacBook with the lid closed sleeps unless it has power and an external
  display, and its built-in camera is off with the lid closed. Use a USB
  camera in that case.

## Files

| File | What it does |
| --- | --- |
| `mediamtx.yml` | MediaMTX settings: local only, HLS, camera on demand |
| `bin/capture.sh` | ffmpeg command that reads the camera |
| `bin/install.sh` | starts MediaMTX at login |
| `bin/tunnel-setup.sh` | creates and starts the Cloudflare Tunnel |
| `bin/uninstall.sh` | stops and removes both services |

Logs are in `logs/`.

## Notes

- Starting `bin/capture.sh` from some terminals or app sandboxes can hang
  on camera access. Test through the service and the page instead.
- If the camera sees other people, check the notice and consent rules that
  apply to you before using it. Audio is off.
