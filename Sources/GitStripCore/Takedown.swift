import Foundation

/// Where to report the attack itself so it is taken down: the repository, the fake recruiter's
/// profile or job advert, malicious packages, and the sample for researchers. Police reports are in
/// ReportingContacts; these are the platforms. Every address was checked on the date below.
public enum Takedown {
    public static let checked = "December 2026"

    public struct Destination: Sendable, Hashable, Identifiable {
        public let name: String
        public let what: String
        public let url: String
        public var id: String { url }
    }

    public static let github = Destination(name: "GitHub", what: loc("Report the repository and the account: on the account's page choose Block or report ▸ Report abuse, and say it delivers malware in a fake job interview."),
                                           url: "https://support.github.com/contact/report-abuse")
    public static let gitlab = Destination(name: "GitLab", what: loc("Use Report abuse on the user's profile or the project, and say it delivers malware."),
                                           url: "https://docs.gitlab.com/user/report_abuse/")
    public static let bitbucket = Destination(name: "Bitbucket (Atlassian)", what: loc("Report malware hosted on Bitbucket Cloud with the repository link."),
                                              url: "https://www.atlassian.com/trust/report-abuse")
    public static let linkedInJob = Destination(name: loc("LinkedIn — job advert"), what: loc("On the job post choose More ▸ Report this job and pick the scam option."),
                                                url: "https://www.linkedin.com/help/linkedin/answer/a513290")
    public static let linkedInProfile = Destination(name: loc("LinkedIn — fake profile"), what: loc("On the recruiter's profile choose More ▸ Report / Block ▸ Report ▸ fake account."),
                                                    url: "https://www.linkedin.com/help/linkedin/answer/a1338436")
    public static let discord = Destination(name: "Discord", what: loc("Report the account and messages to Discord Trust & Safety."),
                                            url: "https://discord.com/safety/360044103651-reporting-abusive-behavior-to-discord")
    public static let npm = Destination(name: "npm", what: loc("If a package in the project is malicious, use Report malware on the package's npm page."),
                                        url: "https://docs.npmjs.com/reporting-malware-in-an-npm-package/")
    public static let pypi = Destination(name: "PyPI", what: loc("If a Python package is malicious, use Report project as malware on its PyPI page."),
                                         url: "https://pypi.org/security/")
    public static let malwareBazaar = Destination(name: "MalwareBazaar (abuse.ch)", what: loc("Share the sample with researchers so security products learn to block it. Export it from GitStrip's holding area first (a zip with the password “infected”). Uploading needs a free abuse.ch account."),
                                                  url: "https://bazaar.abuse.ch/upload/")
    public static let safeBrowsingMalware = Destination(name: "Google Safe Browsing", what: loc("Report web addresses that serve malware, so browsers warn other people."),
                                                        url: "https://safebrowsing.google.com/safebrowsing/report_badware/")

    /// VirusTotal's page for a file hash. Opening it sends only the hash, never the file.
    public static func virusTotal(sha256: String) -> Destination {
        Destination(name: "VirusTotal", what: loc("Look up the file's SHA-256 to see whether security vendors already know it. Only the hash is sent."),
                    url: "https://www.virustotal.com/gui/file/\(sha256)")
    }

    /// The destinations that apply to a record, most specific first.
    public static func relevant(for r: EvidenceRecord) -> [Destination] {
        var list: [Destination] = []
        let link = (r.fetchedFrom ?? "") + " " + r.incident.downloadURL + " " + r.incident.profileLinks
        let lower = link.lowercased()
        if lower.contains("github.com") || r.incident.deliveryMethod.contains("Git repository") { list.append(github) }
        if lower.contains("gitlab.com") { list.append(gitlab) }
        if lower.contains("bitbucket.org") { list.append(bitbucket) }
        if r.incident.platform == "LinkedIn" || lower.contains("linkedin.com") { list += [linkedInJob, linkedInProfile] }
        if r.incident.platform == "Discord" { list.append(discord) }
        let locations = r.findings.map { $0.location.lowercased() }
        if locations.contains(where: { $0.contains("package.json") || $0.contains("node_modules") || $0.contains(".npmrc") }) { list.append(npm) }
        if locations.contains(where: { $0.contains("setup.py") || $0.contains("pyproject") || $0.contains("requirements") }) { list.append(pypi) }
        if !r.indicators.urls.isEmpty || !r.indicators.domains.isEmpty { list.append(safeBrowsingMalware) }
        if r.flaggedMalicious { list.append(malwareBazaar) }
        if let sha = r.source.digests?.sha256 { list.append(virusTotal(sha256: sha)) }
        return list
    }
}
