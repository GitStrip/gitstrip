# Evidence, reports and takedowns

GitStrip keeps a record of every archive it checks and turns it into one PDF for the police, the job site, the platforms that can take the attack down, and your bank.

- [Evidence and PDF reports](#evidence-and-pdf-reports)
- [Getting it taken down](#getting-it-taken-down)
- [Where to report](#where-to-report)

If you already ran something, start with [If you ran it](https://gitstrip.github.io/if-you-ran-it/) on the website.

## Evidence and PDF reports

Every archive GitStrip checks gets an evidence record, kept for **3 months** by default (30 days to a year in Settings, or until you delete it with **Keep until I delete it**) so you have time to report it. Police, banks and employers can take weeks to ask for evidence; GitStrip notifies you three days before anything is deleted. A record holds:

- What was checked: name, path, size, modification date, and MD5, SHA-1 and SHA-256 hashes (investigators and antivirus vendors match on these). Hashes of every nested archive.
- The archive's file list, as listed by the archive.
- Every finding: location, rule, rating, trigger, indicators, size, SHA-256 and **the full contents as plain text**.
- Indicators of compromise pulled from the findings: URLs, domains, IP addresses, email addresses and browser extension IDs.
- What was stripped and kept, and whether verification passed.
- **Your account**, from the **Report details** form that opens after a detection:
  - who contacted you: the name, role and company they claimed, website, email addresses, phone numbers, profile links, and how they described themselves;
  - where they first contacted you, the job offered, how the file was delivered (direct share, link, repository, cloud drive, during a call) and the link itself;
  - dates of first contact and of receiving the file;
  - whether there was a video call, on which platform, and who appeared on it;
  - whether you ran anything, and any losses;
  - screenshots (video call, chats, their profile, the job advert). Capture part of the screen, add image files, paste, or drag them in. Each is re-encoded as a PNG and hashed.

**Malicious code is never stored as a runnable file.** Records are JSON text (`<id>/record.json`, screenshots in `<id>/attachments/`) in `~/Library/Application Support/GitStrip/Evidence/`, in a folder only you can open (0700), readable only by you (0600), never with an executable bit, and never written out under the original file name. Binary content is stored as the printable strings found in it.

**Encrypted at rest.** Records hold personal details — yours and the scammer's — so record files and screenshots are encrypted with AES-256-GCM. The key is random, made on first use and kept in your login keychain as "GitStrip evidence key"; it never leaves the Mac. Records from older versions are encrypted the first time they are read. Deleting the keychain item makes the records unreadable (they are then purged on the normal schedule). Exported PDFs and JSON are not encrypted: store and send them with care.

What else GitStrip stores, and the few network requests it makes, are listed in [Privacy](privacy.md).



The **PDF report** opens with a cover naming GitStrip, what it does and where to get it, so anyone who receives a report can find the tool. It continues with numbered, colour-coded sections. Every question from the report form is printed with its answer, or "Not answered", as selectable text. The **PDF report** (**Save PDF Report…** in the report form or the Evidence window, or `gitstrip-scan --record-pdf <id> report.pdf`) contains all of the above in one document: the verdict, hashes, nested archives, your account, what happened to the original, indicators of compromise, every finding with its code printed as numbered plain text, the archive listing, and each screenshot on its own page with its caption and hash. Web addresses, email addresses and domains are defanged (`hxxps://evil[.]com`) so nothing in it can be clicked. **JSON…** saves the full record for investigators. The PDF also includes [Getting it taken down](#getting-it-taken-down) and, if you added it, the results of [Check This Mac](using-the-app.md#check-this-mac).

If you already ran something from a suspicious project, the **Already ran it?** button lists what to do, in order.

## Getting it taken down

Police reports rarely get a repository or fake profile removed quickly; the platforms do. The Evidence window, the result screen and the PDF list the places that apply to each record — GitHub, GitLab or Bitbucket abuse reports for the repository, LinkedIn's job-advert and fake-profile reports, Discord, npm and PyPI malware reports for packages, Google Safe Browsing for malicious web addresses, MalwareBazaar for the sample, and a VirusTotal lookup by SHA-256 (only the hash is sent, and only when you click). The list is in [`Sources/GitStripCore/Takedown.swift`](../Sources/GitStripCore/Takedown.swift).

## Where to report

The report screens and the PDF list the official places to report for the country you choose (a best guess from your Mac's region setting until you pick one). They cover the UK (England, Wales and Northern Ireland: Report Fraud, which replaced Action Fraud in December 2025; Scotland: Police Scotland), Ireland, the US, Canada, Australia, New Zealand, France, the Netherlands, Germany, Singapore and India, with general advice for everywhere else. On top of that come the steps that apply anywhere: the platform, the file host, the impersonated company, your bank and your employer. The list is in [`Sources/GitStripCore/ReportingContacts.swift`](../Sources/GitStripCore/ReportingContacts.swift). Please send corrections, with a link to the official page (see [CONTRIBUTING.md](../CONTRIBUTING.md#updating-contacts-and-takedown-pages)).
