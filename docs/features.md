# Two apps, one product

The macOS and Windows apps do the same things. They do not look the
same: the macOS app should look like Apple made it, and the Windows app
like Microsoft did.

## The same in both

- **Features**, and what they do when used: what a scan starts, stops,
  keeps and warns about.
- **Defaults and limits**, such as the port range and the size of subnet
  that needs a confirmation.
- **Words.** A thing has one name in both apps, apart from the spelling
  of titles (Title Case on macOS, sentence case on Windows).
  These are agreed (spelled here as on Windows):

  | What | Word |
  | --- | --- |
  | What a scan finds | device |
  | What is typed on the Port scan page | host |
  | What a scan is going to look at | address ("254 addresses") |
  | The page that finds devices | Discovery |
  | The usual method | TCP, multicast and ARP |
  | Ending a scan early | Stop, and then "Scan stopped" |
  | Finding a row in the results | Search |
  | A scan that found nothing | "No devices found". Advice: check the subnet, try ICMP ping, and on macOS check Local Network access |

- **Exported data:** the same columns, in the same order.
- **Version numbers:** the first two numbers mean the same set of
  features on the engine, macOS and Windows. All three start at 2.0.0.
- **What a scan means.** That comes from the engine and is never worked
  out in an app.

## Each app's own

- **Layout, controls, icons, colors, menus and shortcuts.** Use the
  system's own parts, and look at how the system's own apps do it:
  Finder, Activity Monitor and System Settings on macOS; File Explorer,
  Task Manager and Settings on Windows.
- **What only one system has**, such as the menu bar and Local Network
  access on macOS, or the app theme setting on Windows.

Do not copy a layout from one app to the other. Take the feature, then
ask how that system's own apps would show it.

## Who has what

One row per feature, so that work done on one machine shows what the
other still needs. Update it in the pull request that changes it.

"To do" means wanted but not built. "Check" means built, but nobody has
yet tried it on a real machine of that kind. "–" means it does not apply.

| Feature | Engine | macOS | Windows |
| --- | :---: | :---: | :---: |
| Discovery: TCP, mDNS, SSDP, ARP, ping | ✓ | ✓ | ✓ |
| Names, MAC addresses, manufacturers | ✓ | ✓ | ✓ |
| Port scans with service names | ✓ | ✓ | ✓ |
| Kind of device (`host_detail.kind`), as an icon | ✓ | ✓ | ✓ |
| The router recognised from the default route | ✓ | Check | Check |
| A device without a hostname is called after its manufacturer | – | Check | ✓ |
| Column headings hidden until there are results | – | Check | ✓ |
| Details of the selected device | – | ✓ | ✓ |
| Summary of the network in the details, while no device is selected | – | Check | ✓ |
| Selecting several rows | – | ✓ | ✓ |
| Resizing and hiding columns | – | ✓ | ✓ |
| Moving columns | – | ✓ | To do |
| Scan Ports runs in the details, without leaving Discovery | – | Check | ✓ |
| Scan Ports starts the scan at once | – | ✓ | ✓ |
| Open in browser: one HTTP entry before a port scan | – | Check | ✓ |
| Open in browser: every open web port after one | – | ✓ | ✓ |
| Which ports have a web page, and if it is HTTPS (`port.web`) | ✓ | Check | ✓ |
| The other of HTTP and HTTPS in the menu of a port | – | Check | Check |
| Copy as text, CSV export | – | ✓ | ✓ |
| The same CSV columns from both apps (`protocol/export`) | – | Check | ✓ |
| A reason when an export cannot be saved | – | Check | ✓ |
| The last devices of a network shown at launch | – | Check | ✓ |
| Scan at launch on a network scanned before | – | Check | ✓ |
| New devices marked, and those not seen in a scan listed | – | Check | ✓ |
| Port results kept between launches | – | Check | ✓ |
| Port results shown only on their own network, for the same device | – | Check | ✓ |
| Recently used subnets | – | To do | ✓ |
| Recently used hosts | – | Check | ✓ |
| The last subnet is dropped once the computer has left that network | – | Check | ✓ |
| Port scan of a single port; hosts from Discovery to pick from | – | ✓ | ✓ |
| All 65,535 ports scanned unless chosen otherwise | – | Check | ✓ |
| Settings offer the well-known ports, all, or a custom range | – | Check | ✓ |
| A port scan says when a silent device is on none of this computer's networks (`off_network`) | ✓ | Check | ✓ |
| Timeout for one port scan, and a warning when it makes it slow | ✓ | Check | ✓ |
| Time left during a port scan | – | Check | ✓ |
| The window opens as it was closed | – | ✓ | ✓ |
| A button to the releases page, not in a version a store updates | – | Check | ✓ |
| The agreed words | – | Check | ✓ |
| Every action in the menu bar | – | Check | – |
| Copy diagnostics for a bug report, with or without names and addresses | – | Check | ✓ |
