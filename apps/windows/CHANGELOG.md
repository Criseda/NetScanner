# Changelog

## Unreleased

- A Mac is listed with the name its owner gave it. Before, some had one that
  macOS made up, such as "MAC-12AB34".
- The scan fields, the results and the details of a device each have a
  rounded panel again, as in the Settings of Windows 11.
- A port scan says early on when the device does not answer and this PC is
  not on its network, for example because Wi-Fi is off. Before, it ran to
  the end, and then said that there were no open ports. The scan can be
  stopped or left to finish. If nothing is found, the page says "No answer",
  and the result is not saved.
- Ports to scan in Settings is a choice of the well-known ports, all ports
  or a range of your own. Before, it was only a box for a range.
- The window no longer stops responding when a scan starts or ends, or the
  network changes, while Windows is busy, as in the first minutes after the
  PC was turned on. It waited until Windows had started the engine, and had
  listed the network adapters, which also took a moment each time on a PC
  with many of them, such as those of virtual machines and VPNs.
- "Open in browser" and double-click use HTTPS for Webmin (port 10000) and
  IIS remote admin (8172), which usually do not open with HTTP. The menu of
  a port that usually uses HTTPS now offers HTTP as well, for a service set
  up without it. Only 80 and 443 have no second choice. Which ports have a
  web page, and whether it is HTTPS, now comes from the engine. Port
  results saved by an earlier version do not have it: for a few devices,
  such as Home Assistant and Plex, the command is back after the next scan
  of their ports.
- The columns of both tables can be resized: drag the edge of a heading, or
  double-click it to fit the column to its content. A right-click on the
  headings lists the columns to show or hide, and has Reset columns. With the
  keyboard, Ctrl+Left and Ctrl+Right on a heading change its width, and
  Shift+F10 opens that menu. The app remembers the columns of each table.
  Copied rows, tables and exported files still have every column.
- Several devices or ports can be selected, with Ctrl+click, Shift+click
  and Ctrl+A. The menu of a row is for all of them: it copies their rows or
  one column, and opens the web pages of up to 10 ports. With several
  devices selected, the details only say how many, as does the status bar.
- Ctrl+C copies the whole selected rows, with the headings of the table, to
  paste into a spreadsheet or a note. Before, it copied only the address.
- The list keeps its scroll position when it is sorted or filtered, and the
  ports keep their selection as the devices do.
- The question before a slow port scan comes when it should. The engine
  starts with fewer probes at once than the app assumed, so 1,024 ports
  with a timeout of 60 seconds took three minutes without a question.
- The time left of a port scan was far too short when the host did not
  answer the first probes, and could go up with a long timeout.
- The scan pages have the layout of File Explorer and Task Manager: the
  title and the commands share the first line, the fields of the scan are
  below it, and the results fill the rest of the window, with a status bar
  at the bottom. Method and Identify devices are under Options, which says
  so when they are not as usual. Scan turns into Stop while a scan runs.
  The explanations are on the empty pages only.
- While no device is selected, the details show a summary of the network:
  how many devices there are, how many are new or unidentified, when the
  last scan was, and the name of the network, the address of this PC, the
  router and the address range. What is not known is left out, such as what
  is new after the first scan of a network, or the router of a range that
  this PC is not on.
- "Copy diagnostics" under About in Settings, and in the message when a scan
  fails, copies what a bug report needs: the versions of the app, its engine
  and Windows, and the output of the last scan. It can leave out the names,
  addresses and MAC addresses of your devices. The scan pages no longer
  have an Engine output section, so that the results get its room.
- The copy without names and addresses also leaves out a name or address
  that was cut off, as at the end of a scan that was stopped.
- The app says the same as the macOS app: what a scan finds is called a
  device, and a scan is stopped, not cancelled, since what it found stays.
  "Host" is only the address you type on the Port scan page. The search
  boxes say "Search" and the page is called Discovery, as in the sidebar.
  An exported list of devices is named `devices` instead of `hosts`.
- Scan ports on a device stays on the Discovery page: the details of the
  device open and its ports show up there as they are found, with the
  progress and a Stop button. Selecting another device does not stop the
  scan, and scanning another one does. Esc stops the scan in the details
  when the device it is for is shown. The Port scan page keeps its own host
  and results.
- View ports opens the details as well. "Open in Port scan", there and in
  the menu of a device, is for other ranges and everything known about a
  port.
- After a scan, devices that were not on this network before are marked as
  New, for a day. Those known from earlier scans that did not answer are
  listed below the others, under "Not seen in this scan", with the time
  they were last seen, for up to 90 days. That does not say that they are
  gone: a quiet device can miss a scan. Nothing is new at an address that
  was never scanned before.
- The exported list of devices and the copied table include the devices
  that were not seen, and have a new last column: `status` is `new`,
  `not_seen` or empty.
- The app scans by itself when it opens on a network that you have scanned
  before. The saved devices stay on screen and are updated one by one, and
  they stay if you stop the scan or it fails. It never does this on a new
  network, on one that the computer is not on, or with more than 4,096
  addresses. "Scan when the app opens" in Settings turns it off.
- While a scan runs, a device moves to its place in the list as soon as its
  name is known, and the list no longer jumps to the top at the end.
- The app opens with the devices that the last scan of this network found,
  marked as saved and with their age. They are kept on this PC only, for 90
  days, and only shown on the network they were found on, which the app
  recognises by its router. Clear history in Settings deletes them.
- Discovery has a details pane at the right. It shows everything about the
  selected device, with its open ports as a list, and its values can be
  selected. The button next to Export and Alt+Shift+P show and hide it, and
  the app remembers that. In a narrow window it lies over the page.
- A double-click or Enter on a device shows its details. They opened the
  Port scan page before, which the button in the row still does.
- The selected device stays selected when the list is sorted or filtered
  and when a scan starts again.
- The window opens where it was closed, at the same size and maximised if
  it was. If that monitor is gone, it opens on the nearest one.
- With the app open twice, a setting changed in one window is no longer
  undone by the other.
- The message in an empty list is in the middle of a small window, and no
  longer cut off.
- Settings has a button that opens the page with the releases of this app.
  The app does not look for new versions by itself. The Microsoft Store version
  does not have the button, since the Store updates it.
- "Clear history" during a port scan also counts for that scan: its result
  was still saved when it was done.

## 2.0.2

- The first scan suggests the network with the internet connection. It
  could suggest one of Hyper-V, WSL or VMware, because the networks were
  sorted as text. Virtual networks are now last in the list, and VPN
  tunnels are left out.
- The list of networks follows the computer while the app is open, and so
  does the suggested subnet until you change or scan it.
- A subnet saved from the last scan is no longer suggested when it was
  this computer's network and the computer has left it. One you typed for
  another network stays.
- Scan ports on a device starts the scan at once, with the default ports
  from Settings, and replaces a port scan that is still running. Before,
  it only filled in the address, and during another scan it did nothing.
- View ports, now also in the menu of a device, shows the last result
  without scanning. If another scan is running, the page says so.
- Saved port results only show up on the network they were found on, and
  for the same device. Before, the ports of your router at home could
  appear on the router of another network with the same addresses. On a
  network that cannot be recognised, results last until the computer
  changes networks or the app closes.
- The app only runs the engine it comes with. If that is missing, it says
  so, and no longer starts another program called `ns` that it finds on
  the PATH.
- Each device has an icon for what it is: a router, TV, phone, printer and
  so on, with one of its own for this PC. The tooltip and Narrator name it,
  and the filter finds it. "Identify devices" has to be on.
- A device without a hostname is called after its manufacturer, as in
  "Espressif device", or else its kind, as in "Phone". It is in lighter
  text, and sorting, copying and exporting still use only real hostnames.
- The column headings are hidden until there are results.
- The Host box of Port scan lists the devices Discovery found, and then
  recent hosts. Typing finds one by its name too.
- The exported list of devices has a new last column, `kind`, such as
  `printer` or `router`. The other columns are as before.
- What you copy can still be pasted after the app closes.
- "Everything (as a table)" under Copy now has tabs between the columns,
  so it pastes into the cells of a spreadsheet. The columns are in the
  order of the table, and the kind of device comes last.
- "Open in browser" on a device lists the web pages its port scan found,
  and is left out when there are none. Until a port scan has looked at
  port 80 it is one entry, for HTTP. A port has it only if it is for the
  web, with HTTPS as a second choice where that is not certain.
- Double-clicking a port, or Enter, opens its web page. It copied the
  address before, which Ctrl+C and the menu still do.
- A single port, such as 80, can be scanned. There are two presets, the
  well-known ports and all ports; any other range can be typed.
- The timeout of a port scan has moved to Options. Once it is set, the
  button shows it.
- Tab, Esc and the arrow keys no longer empty the Subnet and Host boxes.
  Scan was then off, so a scan was hard to start without a mouse.
- Narrator reads the whole row of a device or port, and says how a table
  is sorted, when a scan starts and ends, what was copied or saved, and
  what is wrong with an address or port range. Before, it only read the
  name of a device or port, and the rest was only on screen.
- Enter on a device opens it in Port scan, as a double-click does. Ctrl+C
  also copies a row that was reached with Tab.
- Port results are forgotten after 90 days. Those saved by older versions
  are dropped, as they do not say which network they are from.

## 2.0.1

- The minimize, maximize and close buttons are visible when the app theme
  is light and Windows is dark. They were white on light gray.
- Ready for the Microsoft Store, which lists the app as NetScanner IP.
- A [privacy policy](../../PRIVACY.md): the app collects nothing.

## 2.0.0

- The engine, the macOS app and this app now share a version number: the
  same first two numbers mean the same set of features in all three.
- New app icon, the same on Windows and macOS: a network inside a scan
  frame, with the device just found in yellow.
- Port scans cover all 65,535 ports by default, and a wide range no
  longer asks first. With a fixed timeout per port, the app asks when the
  scan could take more than a minute.
- A cancelled or failed scan no longer says that nothing was found. After
  a cancelled port scan, the page could claim that every port of the host
  scanned before it was closed, and Copy and Export named that host.
- The menu of a row in either table opens from the keyboard (Shift+F10 or
  the menu key).
- Screen readers name a row by its host or port instead of reading out
  the app's internal data.
- The installer no longer deletes other files in the folder it installs
  into: it only empties NetScanner's own folder before an upgrade.
- A CSV export that cannot be written shows an error. It no longer closes
  the app, or saves the results in Documents instead of the chosen file.
- A device's name can no longer run as a formula when copied rows or
  names are pasted into a spreadsheet, as already in exported files.
- The default scan method is called "TCP, multicast and ARP", as in the
  macOS app.
- The installer has a Windows 11 look, light or dark with Windows, and
  shows the app's icon.

Notes for 1.3.0 and older are in the
[old repository](https://github.com/Criseda/NetScannerDesktop/releases).
