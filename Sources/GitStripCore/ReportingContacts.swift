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
        Contact(loc("The site or app where they contacted you"), loc("Report the profile and the job advert (LinkedIn, Upwork, Telegram, Discord…) so they cannot target the next person.")),
        Contact(loc("Where the file was hosted"), loc("Report the repository, file or link to its host (GitHub, GitLab, Bitbucket, Google Drive, Dropbox…) so it is taken down.")),
        Contact(loc("The company they pretended to be"), loc("Real companies are often impersonated. Their security or HR team will want to know, and may already be collecting reports.")),
        Contact(loc("Your bank, card provider or crypto exchange"), loc("Straight away if money, cards or crypto may be involved. Speed matters for stopping or recovering payments.")),
        Contact(loc("Your employer's security team"), loc("If a work computer, work account or work code was anywhere near the project.")),
    ]

    public static let all: [ReportingRegion] = [
        ReportingRegion(
            id: "GB", name: loc("United Kingdom — England, Wales or Northern Ireland"),
            contacts: [
                Contact("Report Fraud", loc("The national fraud and cyber crime reporting service, run by the City of London Police. It replaced Action Fraud in December 2025."),
                        url: "https://www.reportfraud.police.uk", phone: "0300 123 2040"),
                Contact("Suspicious Email Reporting Service", loc("Forward scam emails to report@phishing.gov.uk, and scam texts to 7726.")),
            ],
            emergency: loc("999 if you are in danger or a crime is happening now"), note: nil),
        ReportingRegion(
            id: "GB-SCT", name: loc("United Kingdom — Scotland"),
            contacts: [
                Contact("Police Scotland", loc("Fraud and cyber crime in Scotland is reported to Police Scotland, not to Report Fraud."),
                        url: "https://www.scotland.police.uk", phone: "101"),
                Contact("Suspicious Email Reporting Service", loc("Forward scam emails to report@phishing.gov.uk, and scam texts to 7726.")),
            ],
            emergency: loc("999 if you are in danger or a crime is happening now"), note: nil),
        ReportingRegion(
            id: "IE", name: loc("Ireland"),
            contacts: [
                Contact("An Garda Síochána", loc("Report fraud and cyber crime at your local Garda station. Serious cases are passed to the Garda National Economic Crime Bureau or Cyber Crime Bureau."),
                        url: "https://www.garda.ie"),
            ],
            emergency: loc("999 or 112"), note: nil),
        ReportingRegion(
            id: "US", name: loc("United States"),
            contacts: [
                Contact("FBI Internet Crime Complaint Center (IC3)", loc("The main federal reporting point for online fraud, malware and cyber crime."),
                        url: "https://www.ic3.gov"),
                Contact("Federal Trade Commission", loc("Report scams and fake job offers."), url: "https://reportfraud.ftc.gov"),
                Contact(loc("Local police"), loc("A local police report can help with banks and insurers.")),
            ],
            emergency: "911", note: nil),
        ReportingRegion(
            id: "CA", name: loc("Canada"),
            contacts: [
                Contact("Canadian Anti-Fraud Centre", loc("National reporting for fraud and cyber crime. Reports are shared with the RCMP's National Cybercrime Coordination Centre."),
                        url: "https://reportcyberandfraud.canada.ca", phone: "1-888-495-8501"),
                Contact(loc("Local police"), loc("The RCMP asks victims to report to local police as well.")),
            ],
            emergency: "911", note: nil),
        ReportingRegion(
            id: "AU", name: loc("Australia"),
            contacts: [
                Contact("ReportCyber (Australian Cyber Security Centre)", loc("Report cyber crime to police, especially if you lost money or information."),
                        url: "https://www.cyber.gov.au", phone: "1300 292 371 (1300 CYBER1)"),
                Contact("Scamwatch", loc("Report scams where nothing was lost, to help warn others."), url: "https://www.scamwatch.gov.au"),
            ],
            emergency: "000", note: nil),
        ReportingRegion(
            id: "NZ", name: loc("New Zealand"),
            contacts: [
                Contact("National Cyber Security Centre", loc("Report cyber security incidents and scams (CERT NZ is now part of the NCSC)."),
                        url: "https://www.ncsc.govt.nz", phone: "0800 114 115"),
                Contact("New Zealand Police", loc("Report crime that is not an emergency."), url: "https://www.police.govt.nz", phone: "105"),
            ],
            emergency: "111", note: nil),
        ReportingRegion(
            id: "FR", name: loc("France"),
            contacts: [
                Contact("17Cyber", loc("Official help and diagnosis for victims of cyber crime, from the police, gendarmerie and Cybermalveillance.gouv.fr."),
                        url: "https://www.17cyber.gouv.fr"),
                Contact("THESEE", loc("Online complaint (plainte en ligne) for internet scams, through service-public.fr."),
                        url: "https://www.service-public.fr"),
                Contact("Info Escroqueries", loc("Advice line for scams."), phone: "0 805 805 817"),
            ],
            emergency: loc("17 or 112"), note: nil),
        ReportingRegion(
            id: "NL", name: loc("Netherlands"),
            contacts: [
                Contact("Politie", loc("Report fraud (aangifte) online or by phone."), url: "https://www.politie.nl", phone: "0900 8844"),
                Contact("Fraudehelpdesk", loc("Report and get advice on fraud."), url: "https://www.fraudehelpdesk.nl", phone: "088 786 73 72"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "DE", name: loc("Germany"),
            contacts: [
                Contact("Polizei", loc("Report online fraud at any police station or through your state police's online station (Onlinewache).")),
            ],
            emergency: "110", note: nil),
        ReportingRegion(
            id: "IT", name: loc("Italy"),
            contacts: [
                Contact("Polizia Postale e delle Comunicazioni", loc("Report online crime through the Commissariato di P.S. online. A formal complaint (denuncia) is made at a Polizia Postale office or any police station."),
                        url: "https://www.commissariatodips.it"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "ES", name: loc("Spain"),
            contacts: [
                Contact("Policía Nacional / Guardia Civil", loc("Make a complaint (denuncia) at a police station or Guardia Civil post. Online complaints cover only some offences and must be confirmed in person."),
                        url: "https://www.policia.es"),
                Contact("INCIBE 017", loc("Free, confidential national cyber security helpline, open every day from 8:00 to 23:00. It gives advice; it does not take police reports."),
                        url: "https://www.incibe.es/linea-de-ayuda-en-ciberseguridad", phone: "017"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "SG", name: loc("Singapore"),
            contacts: [
                Contact("Singapore Police Force", loc("Make a police report online through the police e-services."), url: "https://www.police.gov.sg"),
                Contact("ScamShield Helpline", loc("Check suspected scams; it can connect scam victims to their bank. It cannot take police reports."),
                        url: "https://www.scamshield.gov.sg", phone: "1799"),
            ],
            emergency: "999", note: nil),
        ReportingRegion(
            id: "IN", name: loc("India"),
            contacts: [
                Contact("National Cyber Crime Reporting Portal", loc("Report cyber crime and financial fraud."), url: "https://cybercrime.gov.in", phone: "1930"),
            ],
            emergency: "112", note: nil),
        ReportingRegion(
            id: "OTHER", name: loc("Another country"),
            contacts: [
                Contact(loc("Your national police"), loc("Most police forces take reports of online fraud, many through an online form. Search your police force's website for \"report cyber crime\".")),
                Contact(loc("Europol's list of national reporting sites"), loc("For EU countries: links to each country's online reporting service."),
                        url: "https://www.europol.europa.eu/report-a-crime/report-cybercrime-online"),
            ],
            emergency: loc("your local emergency number"), note: nil),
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
