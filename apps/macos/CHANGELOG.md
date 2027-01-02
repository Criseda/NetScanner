# Changelog

## Unreleased

- A Mac is listed with the name its owner gave it. Before, some had one that
  macOS made up, such as "MAC-12AB34".
- A port scan says early on when the device does not answer and this Mac is
  not on its network, for example because Wi-Fi is off. Before, it ran to
  the end, and then said that there were no open ports. The scan can be
  stopped or left to finish. If nothing is found, the page says "No Answer",
  and the result is not saved.
- Ports to scan in Settings is a choice of the well-known ports, all ports
  or a range of your own. Before, it was only a field for a range.
- "Open in Browser" and double-click also work for services with a web page
  that are not filed under Web: Node-RED, Jellyfin, Deluge, Home Assistant,
  NATS monitoring, Envoy, RabbitMQ and Plex. Webmin (port 10000) and IIS
  remote admin (8172) open with HTTPS. For a service that is set up
  differently, the menu of a port also offers the other of HTTP and HTTPS,
  except on 80 and 443. Which ports have a web page, and
  whether it is HTTPS, now comes from the engine.
- Exported CSV files have the same columns as those of the Windows app, so
  a script can read either. **A script that reads the old files needs a
  change:** the names are now `ip_address`, `hostname` and so on, whatever
  the language of the Mac, and the address comes first. New are
  when a device was found (`found_at`), its kind, whether it is `new` or was
  `not_seen` in the last scan (`status`), and in a list of ports the
  address of the device they belong to. Devices that were not seen are in the
  file too, after the others.
- Copied rows of devices also say when each was found, what kind of device it
  is ("This Mac" for this one), and its status, and "None open" after a port
  scan that found nothing.
- A device's name that starts with a `"` also gets a `'` in front in copied
  rows. A spreadsheet took it as the start of a quoted cell, which could
  hide a formula or swallow the cells after it. An accent right after such a
  character, or after `=`, `+`, `-` or `@`, no longer gets a name past the
  check.
- A CSV export that cannot be saved shows an alert with the reason. Nothing
  was said before.
- Port scans look at all 65,535 ports unless you choose otherwise, as in
  the Windows app. Ports 1-1024 stay one click away, and a default you
  saved in Settings stays as it is.
- A port scan can have its own timeout, under Options in the toolbar. The
  button shows the timeout while one is set.
- NetScanner asks before a port scan that a long fixed timeout could make
  take more than a minute, and says how long it could take.
- The hosts of your last eight port scans are in the list of hosts, after
  the devices from Discovery. Clear Recent Hosts empties it.
- A port scan shows about how much time is left, and the status at the
  bottom of the window no longer changes its width while the numbers
  change.
- Opening Settings no longer saves the default ports as your own choice.
- A device without a hostname is called after its manufacturer, such as
  "Espressif device", or else after what it is, such as "Phone". It is in
  gray, since it is not a name the device has: copied rows, the CSV file
  and sorting still use the hostname only. Search finds it, and finds
  this Mac as "This Mac".
- The menu bar has what was only in the toolbar or in a row's menu:
  Export as CSV… (⇧⌘E), Copy All Results, Copy Address, Copy Name, Copy
  MAC Address, Scan Ports, Open in Browser, the discovery method and
  Identify Devices. What does not apply is disabled.
- "Open in Browser" is there before a port scan too, and opens the
  device's address with HTTP. After one it lists every open web port, as
  before, and only goes away when port 80 was scanned and no web page
  was found.
- The column headings are hidden until there are results.
- Settings has a button that opens the page with the releases of this app.
- The same words as in the Windows app: a scan finds "devices", and looks
  at "addresses". "No Devices Found" also says to check the subnet and to
  try ICMP Ping.
- The app opens with the devices that the last scan of this network found,
  with the time of that scan. They are kept on this Mac only, for 90 days,
  and only shown on the network they were found on, which the app recognises
  by its router. A new scan of the same network updates them one by one, and
  they stay if you stop the scan or it fails. "Clear History" in Settings
  deletes them, with the saved ports and the recent hosts.
- Port results are kept between launches, for 90 days. They are only shown
  on the network they were found on and for the same device: an address can
  be another device on another network. On a network that the app cannot
  recognise, they last until the Mac changes networks or the app closes.
  The inspector says which ports were scanned and when, and the time a
  device was found has its date when that was not today.
- A subnet that was this Mac's own network when you scanned it is no longer
  offered once the Mac has left that network: the one it is on now is. The
  field also follows the Mac to another network while the app is open, until
  you change or scan what it holds. A subnet that you typed and scanned
  stays.
- The app scans by itself when it opens on a network that you have scanned
  before. It never does this on a new network, on one that the Mac is not
  on, or with more than 4,096 addresses. "Scan When the App Opens" in
  Settings turns it off.
- After a scan, devices that were not on this network before are marked as
  New, for a day. Those known from earlier scans that did not answer are
  below the list, as not seen in this scan, with the time they were last
  seen, for up to 90 days. That does not say that they are gone: a quiet
  device can miss a scan. Nothing is new at an address that was never
  scanned before.
- Scan Ports on a device stays on the Discovery screen: the inspector
  opens and its ports show up there as they are found, with the progress
  and a Stop button. Selecting another device does not stop the scan, and
  scanning another one does. A stopped scan does not replace the saved
  result. Stop Scan (⌘.) stops the scan in the inspector when the device
  it is for is shown. The Port Scan screen keeps its own host and results.
- The result of a port scan stays with its device. When the address went
  to another one, known by its MAC address, that one no longer gets the
  ports of the device before. The port scan in the inspector stops if a
  new discovery scan does not find its device again.
- The Port Scan screen says which host its results are of.
- "Open in Port Scan", in the inspector and in the menu of a device, is
  for other ports and everything known about each.
- While no device is selected, the inspector shows a summary of the network:
  how many devices there are, how many are new or unidentified, when the last
  scan was, and the name of the network, the address of this Mac, the router
  and the address range. What is not known is left out, such as what is new
  after the first scan of a network, or the router of a range that this Mac
  is not on.
- View ▸ Show Inspector (⌥⌘I), and the app remembers whether the inspector
  was open.
- "Copy Diagnostics" next to the versions in Settings, and where a scan
  failed, copies what a bug report needs: the versions of the app, its
  engine and macOS, and the output of the last scan. It can leave out the
  names, addresses and MAC addresses of your devices.
- After the Mac changed networks, a device that is still listed from the
  network before could be marked as this Mac, and the open ports of the
  device that has its address now could show up on it. Neither happens
  any more. Scan Ports is off for a listed device until the Mac is back on
  its network.

## 2.0.0

- The engine, the Windows app and this app now share a version number:
  the same first two numbers mean the same set of features in all three.
- A device's name can no longer run as a formula when exported or copied
  rows are opened in a spreadsheet: one that starts with `=`, `+`, `-` or
  `@` gets a `'` in front, as in the Windows app.
- Devices have an icon for what they are, such as a router, TV, computer
  or printer, in the list and in the inspector, and this Mac is marked.
  A device NetScanner cannot place has a neutral icon. Search finds kinds
  too.
- New app icon, the same on macOS and Windows: a network inside a scan
  frame, with the device just found in yellow.
- The released app no longer carries a debugging entitlement
  (`get-task-allow`) that let other programs running as you attach to it.

## 0.2.0

- Bundles NetScanner v1.8.0. Port scans find open ports that hosts which
  drop or rate-limit probes used to hide (a router's DNS port, for
  example), and no longer report ports nobody listens on when scanning
  this Mac itself. Discovery with device names finishes in about half
  the time, and 102 more ports show a service name.

## 0.1.0

First version of the native macOS app:

- Discovery (`ns -s`) of a subnet with TCP, multicast and ARP, or ICMP
  ping, optionally identifying devices; this Mac's networks are offered
  as targets, and sweeps above 4,096 hosts ask first.
- Port scans (`ns -p`) with service names, categories and IANA names;
  web ports open in the browser.
- Sortable, searchable tables with customizable columns, a host
  inspector, copy as text and CSV export.
- Scan menu with shortcuts, a Settings window for port scan defaults,
  and an About tab showing the bundled engine version.
- Asks for Local Network access at launch, so the first scan no longer
  finds only this Mac while the permission prompt is pending. Scans wait
  for the answer, and if access is denied, Discovery explains how to
  turn it on.
- Shows MAC addresses, manufacturers and quiet hosts found in the ARP
  table however the app is signed: macOS 27 hides that table from the
  engine but not from the app, so the app reads it and hands it to the
  engine (`--neighbor-table=parent`).
- Bundles NetScanner v1.7.0 as a universal binary.
- Released as `NetScanner-<version>.zip` on GitHub and as the
  `netscanner-app` cask in `criseda/tap` for Homebrew. Not notarized
  yet, so macOS asks to allow the first launch.
