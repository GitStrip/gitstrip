import Foundation

/// Where to report a scam, by country. Used by the app's report screens and printed in the PDF.
///
/// Keep this list factual and conservative: only official services, with a web address or
/// phone number the service publishes itself. Services change their names and numbers
/// (Action Fraud became Report Fraud in December 2025), so `checked` says when the list
/// was last reviewed, and every screen that shows it says so.
public struct ReportingRegion: Identifiable, Sendable, Hashable {
    public struct Contact: Sendable, Hashable {
        public let name: String
        public let what: String
        public let url: String?
        public let phone: String?

        public init(_ name: String, _ what: String, url: String? = nil, phone: String? = nil) {
            self.name = name; self.what = what; self.url = url; self.phone = phone
        }

        /// Web address without the scheme, for printing.
        public var displayURL: String? {
            url.map { $0.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "") }
        }
    }

    public let id: String
    public let name: String
    public let contacts: [Contact]
    public let emergency: String
    public let note: String?

    public static let checked = "December 2026"

    /// Steps that apply wherever you live.
    public static let everywhere: [Contact] = [
        Contact("The site or app where they contacted you", "Report the profile and the job advert (LinkedIn, Upwork, Telegram, Discord…) so they cannot target the next person."),
        Contact("Where the file was hosted", "Report the repository, file or link to its host (GitHub, GitLab, Bitbucket, Google Drive, Dropbox…) so it is taken down."),
        Contact("The company they pretended to be", "Real companies are often impersonated. Their security or HR team will want to know, and may already be collecting reports."),
        Contact("Your bank, card provider or crypto exchange", "Straight away if money, cards or crypto may be involved. Speed matters for stopping or recovering payments."),
        Contact("Your employer's security team", "If a work computer, work account or work code was anywhere near the project."),
    ]

    public static let all: [ReportingRegion] = [
        ReportingRegion(
            id: "GB", name: "United Kingdom — England, Wales or Northern Ireland",
            contacts: [
                Contact("Report Fraud", "The national fraud and cyber crime reporting service, run by the City of London Police. It replaced Action Fraud in December 2025.",
                        url: "https://www.reportfraud.police.uk", phone: "0300 123 2040"),
                Contact("Suspicious Email Reporting Service", "Forward scam emails to report@phishing.gov.uk, and scam texts to 7726."),
            ],
            emergency: "999 if you are in danger or a crime is happening now", note: nil),
        ReportingRegion(
            id: "GB-SCT", name: "United Kingdom — Scotland",
            contacts: [
                Contact("Police Scotland", "Fraud and cyber crime in Scotland is reported to Police Scotland, not to Report Fraud.",
                        url: "https://www.scotland.police.uk", phone: "101"),
                Contact("Suspicious Email Reporting Service", "Forward scam emails to report@phishing.gov.uk, and scam texts to 7726."),
            ],
            emergency: "999 if you are in danger or a crime is happening now", note: nil),
        ReportingRegion(
            id: "IE", name: "Ireland",
            contacts: [
                Contact("An Garda Síochána", "Report fraud and cyber crime at your local Garda station. Serious cases are passed to the Garda National Economic Crime Bureau or Cyber Crime Bureau.",
                        url: "https://www.garda.ie"),
            ],
            emergency: "999 or 112", note: nil),
        ReportingRegion(
            id: "US", name: "United States",
            contacts: [
                Contact("FBI Internet Crime Complaint Center (IC3)", "The main federal reporting point for online fraud, malware and cyber crime.",
                        url: "https://www.ic3.gov"),
                Contact("Federal Trade Commission", "Report scams and fake job offers.", url: "https://reportfraud.ftc.gov"),
                Contact("Local police", "A local police report can help with banks and insurers."),
            ],
            emergency: "911", note: nil),
        ReportingRegion(
            id: "CA", name: "Canada",
            contacts: [
                Contact("Canadian Anti-Fraud Centre", "National reporting for fraud and cyber crime. Reports are shared with the RCMP's National Cybercrime Coordination Centre.",
                        url: "https://reportcyberandfraud.canada.ca", phone: "1-888-495-8501"),
                Contact("Local police", "The RCMP asks victims to report to local police as well."),
            ],
            emergency: "911", note: nil),
        ReportingRegion(
            id: "AU", name: "Australia",
            contacts: [
                Contact("ReportCyber (Australian Cyber Security Centre)", "Report cyber crime to police, especially if you lost money or information.",
                        url: "https://www.cyber.gov.au", phone: "1300 292 371 (1300 CYBER1)"),
                Contact("Scamwatch", "Report scams where nothing was lost, to help warn others.", url: "https://www.scamwatch.gov.au"),
            ],
            emergency: "000", note: nil),
        ReportingRegion(
            id: "NZ", name: "New Zealand",
            contacts: [
                Contact("National Cyber Security Centre", "Report cyber security incidents and scams (CERT NZ is now part of the NCSC).",
                        url: "https://www.ncsc.govt.nz", phone: "0800 114 115"),
                Contact("New Zealand Police", "Report crime that is not an emergency.", url: "https://www.police.govt.nz", phone: "105"),
            ],
            emergency: "111", note: nil),
        ReportingRegion(
            id: "FR", name: "France",
            contacts: [
                Contact("17Cyber", "Official help and diagnosis for victims of cyber crime, from the police, gendarmerie and Cybermalveillance.gouv.fr.",
                        url: "https://www.17cyber.gouv.fr"),
                Contact("THESEE", "Online complaint (plainte en ligne) for internet scams, through service-public.fr.",
                        url: "https://www.service-public.fr"),
                Contact("Info Escroqueries", "Advice line for scams.", phone: "0 805 805 817"),
            ],
            emergency: "17 or 112", note: nil),
        ReportingRegion(
            id: "NL", name: "Netherlands",
            contacts: [
                Contact("Politie", "Report fraud (aangifte) online or by phone.", url: "https://www.politie.nl", phone: "0900 8844"),
                Contact("Fraudehelpdesk", "Report and get advice on fraud.", url: "https://www.fraudehelpdesk.nl", phone: "088 786 73 72"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "DE", name: "Germany",
            contacts: [
                Contact("Polizei", "Report online fraud at any police station or through your state police's online station (Onlinewache)."),
            ],
            emergency: "110", note: nil),
        ReportingRegion(
            id: "SG", name: "Singapore",
            contacts: [
                Contact("Singapore Police Force", "Make a police report online through the police e-services.", url: "https://www.police.gov.sg"),
                Contact("ScamShield Helpline", "Check suspected scams; it can connect scam victims to their bank. It cannot take police reports.",
                        url: "https://www.scamshield.gov.sg", phone: "1799"),
            ],
            emergency: "999", note: nil),
        ReportingRegion(
            id: "IN", name: "India",
            contacts: [
                Contact("National Cyber Crime Reporting Portal", "Report cyber crime and financial fraud.", url: "https://cybercrime.gov.in", phone: "1930"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "OTHER", name: "Another country",
            contacts: [
                Contact("Your national police", "Most police forces take reports of online fraud, many through an online form. Search your police force's website for \"report cyber crime\"."),
                Contact("Europol's list of national reporting sites", "For EU countries: links to each country's online reporting service.",
                        url: "https://www.europol.europa.eu/report-a-crime/report-cybercrime-online"),
            ],
            emergency: "your local emergency number", note: nil),
    ]

    public static func region(_ id: String?) -> ReportingRegion {
        all.first { $0.id == id } ?? all.first { $0.id == defaultID() } ?? all.last!
    }

    /// A best guess from the Mac's region setting; the person can change it.
    public static func defaultID(locale: Locale = .current) -> String {
        let code = locale.region?.identifier ?? ""
        return all.contains { $0.id == code } ? code : "OTHER"
    }
}
