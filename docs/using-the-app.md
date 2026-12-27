# Using the app

How to check something with GitStrip, and what the app does with what it finds. For what happens inside a check, see [How GitStrip works](how-it-works.md).

- [Checking a file or folder](#checking-a-file-or-folder)
- [Holding area](#holding-area)
- [Automatic checks (Downloads watcher)](#automatic-checks-downloads-watcher)
- [Checking a link](#checking-a-link)
- [Check this Mac](#check-this-mac)

## Checking a file or folder

Drag an archive, folder or repository link onto the GitStrip window. You can also drop files on the Dock icon, use Finder's **Open With → GitStrip**, or right-click any file or folder in Finder and choose **Check with GitStrip** (under Quick Actions or Services). A folder can be checked too; it is cleaned in place, after a confirmation that lists every change.

![The Check screen: drop an archive or folder, or paste a repository link](media/screenshots/home-light.webp)

Each finding shows its contents as plain text, never run, with a risk rating and the lines that triggered it. Everything that can be stripped is stripped by default; keeping something takes two explicit confirmations. GitStrip then saves a cleaned copy and checks it again from scratch. The original archive is never modified.

![A test project with two git hooks and a VS Code folder, marked malicious and moved to the holding area](media/screenshots/result-light.webp)

![The lines that triggered the rating, marked in the hook's own code](media/screenshots/code-light.webp)

## Holding area

When GitStrip judges a file malicious — anything rated high or critical that it would strip, **any live git hook** (git never copies hooks when cloning, so one inside a download was put there on purpose, and an innocent-looking hook can start code kept elsewhere), or an archive crafted to show different files to different tools — it moves the original out of Downloads (or wherever it was) **before** showing you the results, and says so:

- It goes to `~/Library/Application Support/GitStrip/Quarantine/<id>/original.held`. The `.held` name means a double-click will not open it, and the file is made read-only.
- **Deleting it permanently is recommended.** The [evidence record](evidence-and-reporting.md) already holds everything a report needs.
- **Move Back…** puts it where it was (renaming it " (restored)" if something else has taken the name), after a warning. **Restore To…** on the Holding Area page (in the sidebar) lets you pick a folder.
- **Export Sample…** saves a copy inside a zip encrypted with the password `infected`, the standard way to hand malware to the police, a security team or researchers (MalwareBazaar, VirusTotal, antivirus vendors). Nothing can extract or run it by accident while it stays zipped, and a README inside lists the hashes and findings.
- Anything left in the holding area is deleted after the retention period (3 months by default), unless its evidence record is marked **Keep until I delete it**.

A folder you drop on GitStrip yourself is not moved automatically; **Move Folder to Holding Area** is offered instead. Folders found by the Downloads watcher are moved.

![The holding area, where malicious downloads wait until you delete or restore them](media/screenshots/holding-light.webp)

## Automatic checks (Downloads watcher)

GitStrip can stay in the menu bar and check new downloads as they land. It is on by default and can be turned off in the window, the menu bar or **Settings**.

- **What it watches:** Downloads (optionally the Desktop) for new archives — by name or by file signature — and for new folders that look like projects. Safari unpacks zips by itself unless you turn off *Safari ▸ Settings ▸ General ▸ "Open 'safe' files after downloading"*.
- **When it checks:** only once a download has stopped changing for two seconds. Partial files (`.crdownload`, `.download`, `.part`…) are ignored.
- **One at a time:** checks run in sequence, and an automatic check refuses anything declaring more than 2 GB.
- **If it finds something malicious:** the file is moved to the holding area, a notification appears, and the results open. If you are busy with another file, the detection waits in a queue (shown in the menu bar and the red banner).
- **If the file is fine:** nothing happens, unless you turn on notifications for clean files.
- **Staying on:** with automatic checks on, closing the window leaves GitStrip running in the menu bar. **Open GitStrip at login** keeps it on after a restart.
- **What it ignores:** files GitStrip put there itself — restored originals and saved cleaned copies.
- **Chat apps' download folders:** archives saved one folder down in Downloads (such as `~/Downloads/Telegram Desktop/`) are checked too, and moved on their own rather than taking the chat app's whole folder with them.
- **Project folders:** code often arrives by `git clone` into a folder such as `~/Code` and never touches Downloads. **Settings** can name project folders; a new repository or archive in one (or in a folder one level down, such as `~/Code/acme`) is checked as it arrives. GitStrip warns but does not move it, since it may be your own work. No permission is needed for these folders.

macOS asks once for permission to access Downloads and to show notifications. If notifications are off, Settings and the menu bar menu say so, with a button that opens GitStrip's page in System Settings ▸ Notifications. Clicking a notification opens that detection; one already on screen goes back in the queue (the menu bar menu lists waiting detections under **Review**).

## Checking a link

Scammers often send a repository link rather than a zip, and opening a clone in VS Code or Cursor can run its tasks before you have looked at anything. **Check a Link…** (⌘L, or drop a web link on the window) downloads the host's own snapshot of one branch — `codeload.github.com/<owner>/<repo>/zip/<ref>`, GitLab's `/-/archive/` and Bitbucket's `/get/` — or the file a direct link points to, into a private folder, and checks it like any other archive (see [Other branches, tags and stashes](how-it-works.md#other-branches-tags-and-stashes) for how every branch is covered). Nothing is cloned and git is never run; the request carries no cookies or personal details. A snapshot has no `.git` folder, so it has no hooks of its own; the check covers editor tasks, package scripts, AI-assistant settings and hidden code. Give the branch they told you to use: scammers sometimes keep the default branch clean. The link goes into the evidence record and the PDF. `gitstrip-scan <link> [--ref <branch>]` does the same from the [command line](command-line.md).

## Check this Mac

*Help ▸ Check This Mac for Signs of Malware…* (also in **Already ran it?**; see [If you already ran it](https://gitstrip.github.io/if-you-ran-it/)) is a read-only look for traces of the malware families used in fake-interview scams: BeaverTail and InvisibleFerret (`~/.n2`, `~/.sysinfo`, `~/.pyp`…), the ClickFake Interview / GolangGhost files in `/var/tmp`, FlexibleFerret's launch agents (`com.zoom.plist` pretending to be Zoom, `com.driver9990as7tpatch.plist`) and fake apps, shell start-up files and cron jobs that download and run code, running programs and network connections that match, and projects in Downloads, Desktop, Documents and common code folders whose `.vscode/tasks.json` runs code when the folder is opened. It changes nothing and needs no password. Specific indicators come from published research (Objective-See, eSentire, Unit 42, Sekoia, SentinelOne, Jamf — listed in `MacCheck.sources`); generic checks are reported as "worth a look", not as proof. It is not an antivirus, and finding nothing does not prove the Mac is clean. Results can be added to the [evidence report](evidence-and-reporting.md). `gitstrip-scan --check-mac` runs the same check.

![Already ran it? Practical first steps, Check This Mac, and where to report in your country](media/screenshots/incident-light.webp)
