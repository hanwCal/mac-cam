# mac-cam

Turn a Mac that is always on into a camera you can open from your phone's
browser. No app on the phone.

- **On demand:** the camera runs only while someone is watching. It turns
  off about 10 seconds after the last viewer closes the page.
- **Visible:** while the camera is on, every screen of the Mac shows a red
  frame and a "CAMERA LIVE" banner above all other apps, with the names of
  the people watching ("Sam and viewer are watching"). A soft chime plays
  when the camera turns on, when someone else starts watching, and when
  someone stops.
- **Sign in once:** a sign-in page asks for the user name and password and
  then remembers that browser for a year. Each person can have their own
  account.
- **Handy viewer:** full-height video with Stop/Watch, Photo (saves the
  current frame), Full screen and Sign out. Leaving the page, switching
  apps or locking the phone stops the stream; coming back resumes it.
- **Plays anywhere:** video is HLS. Expect a delay of a few seconds. Audio
  is off.

```
camera -> ffmpeg -> MediaMTX (this Mac only) -> web/server.py :8888
          (on demand)                            sign-in, viewer page
                                                   |
                 same Wi-Fi:  http://<mac>.local:8888/cam/
                 outside:     tunnel -> your server or Cloudflare -> https://<host>/cam/
```

## Install

```bash
brew install mediamtx ffmpeg
```

```bash
bin/install.sh
```

This starts three login services: MediaMTX, the web front and the screen
overlay. It prints
the address for the same Wi-Fi. The user name and password are created once
and kept in `config.env`, which is not in git.

To give someone their own sign-in, so the banner shows their name while
they watch:

```bash
bin/add-user.sh Sam
```

It prints the new password and keeps it in `config.env` as
`CAM_USER_<n>` / `CAM_PASS_<n>`. User names match without regard to upper
and lower case.

The first time the camera opens, macOS may ask for camera access: click
Allow.

To pick another camera or size, make the red frame and banner fainter
(`OVERLAY_OPACITY`), or make the chimes quieter or turn them off
(`SOUND_VOLUME`), see `config.env.example`. List camera names
with:

```bash
ffmpeg -f avfoundation -list_devices true -i ""
```

## Outside access

Pick one. In both, the sign-in is still checked on the Mac.

### A. A server you own (SSH reverse tunnel)

You need a server with a public HTTPS address and key-based SSH login from
the Mac.

1. On the Mac:

   ```bash
   bin/ssh-tunnel-setup.sh my-server
   ```

   `my-server` is a Host from `~/.ssh/config`. The Mac keeps an SSH
   connection open and the camera page appears on the server at
   `127.0.0.1:18888`, reachable only from the server itself.
2. On the server, forward `/cam/*` to that port. With Caddy:

   ```
   cam.example.com {
       handle /cam/* {
           reverse_proxy 127.0.0.1:18888
       }
   }
   ```
3. Open `https://cam.example.com/cam/` on the phone.

**More than one Mac on the same server:** give each Mac its own page path
and tunnel port. On the second Mac put `CAM_PATH="cam2"` in `config.env`,
run `bin/install.sh`, then `bin/ssh-tunnel-setup.sh my-server 18889`, and
add a second route on the server: `handle /cam2/* { reverse_proxy
127.0.0.1:18889 }`. Each Mac has its own password.

### B. Cloudflare Tunnel

You need a domain managed in Cloudflare.

```bash
brew install cloudflared
```

```bash
bin/tunnel-setup.sh cam.example.com
```

For a second lock, add a Cloudflare Access application for the hostname
(Zero Trust > Access > Applications) that allows only your email.

## Keeping it up

- The services are LaunchAgents: they start when the user logs in and
  restart if they stop. After a reboot someone has to log in once.
- The Mac must not sleep: System Settings > Battery > Options > "Prevent
  automatic sleeping on power adapter when the display is off".
- A MacBook with the lid closed sleeps unless it has power and an external
  display, and its built-in camera is off with the lid closed. Use a USB
  camera in that case.

## Files

| File | What it does |
| --- | --- |
| `mediamtx.yml` | MediaMTX settings (listens on this Mac only) |
| `web/server.py` | sign-in, remember cookie, passes video requests to MediaMTX |
| `web/login.html`, `web/viewer.html` | the two pages |
| `bin/capture.sh` | ffmpeg command that reads the camera |
| `bin/install.sh` | creates the login, builds the overlay, starts the services |
| `bin/add-user.sh` | adds a sign-in for one more person |
| `overlay/main.swift` | the on-screen "CAMERA LIVE" frame and banner, and the chimes |
| `bin/ssh-tunnel-setup.sh` | SSH reverse tunnel to your own server |
| `bin/tunnel-setup.sh` | Cloudflare Tunnel |
| `bin/uninstall.sh` | stops and removes all services |

Not in git: `config.env` (passwords), `run/` (also `viewers.json`, the
names of the people watching now), `logs/`.

## Notes

- Change a password by editing its `CAM_PASS` or `CAM_PASS_<n>` in
  `config.env` and running `bin/install.sh` again. This signs out only the
  browsers of that account. To remove an account, delete its two lines the
  same way.
- `logs/web.log` records each sign-in and when each person started and
  stopped watching.
- After 10 wrong sign-in tries in 10 minutes, sign-in is refused until the
  10 minutes have passed.
- On browsers other than iPhone and iPad Safari, the viewer loads hls.js
  from the jsDelivr CDN.
- Running `bin/capture.sh` by hand from some terminals or app sandboxes can
  hang on camera access. Test through the service and the page instead.
- If the camera sees other people, check the notice and consent rules that
  apply to you before using it.
