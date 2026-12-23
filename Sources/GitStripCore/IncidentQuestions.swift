import Foundation

/// The report form's questions, worded in full, with the answers given. The PDF prints every
/// question in a section the person has started, so a reader can see what was asked and what was not.
public enum IncidentQuestions {
    public struct Item: Sendable, Equatable {
        public let question: String
        /// Nil when not answered.
        public let answer: String?
    }
    public struct Section: Sendable, Equatable {
        public let title: String
        public let items: [Item]
    }

    public static func sections(_ i: IncidentDetails, notes: String = "") -> [Section] {
        func text(_ s: String, defang: Bool = false) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : (defang ? IndicatorExtractor.defang(t) : t)
        }
        func date(_ d: Date?) -> String? {
            guard let d else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.dateStyle = .long
            f.timeStyle = .short
            return f.string(from: d)
        }
        let callAnswered = i.hadVideoCall || !i.callPlatform.isEmpty || !i.callParticipants.isEmpty
        let ranAnswered = i.ranAnything || !i.whatRan.isEmpty
        var sections = [
            Section(title: loc("Who contacted them"), items: [
                Item(question: loc("What name did they use?"), answer: text(i.contactName)),
                Item(question: loc("What role did they claim to have?"), answer: text(i.claimedRole)),
                Item(question: loc("Which company did they say they were from?"), answer: text(i.claimedCompany)),
                Item(question: loc("What company website did they give?"), answer: text(i.companyWebsite, defang: true)),
                Item(question: loc("Which email address(es) did they use?"), answer: text(i.emailAddresses, defang: true)),
                Item(question: loc("Which phone number(s) did they use, including WhatsApp or Telegram?"), answer: text(i.phoneNumbers)),
                Item(question: loc("Which profiles or usernames did they use (LinkedIn, GitHub, Telegram…)?"), answer: text(i.profileLinks, defang: true)),
                Item(question: loc("How did they describe themselves, the company and the job?"), answer: text(i.selfDescription)),
            ]),
            Section(title: loc("How the file reached them"), items: [
                Item(question: loc("Where did they first make contact?"), answer: text(IncidentDetails.displayName(i.platform))),
                Item(question: loc("What job or project did they offer?"), answer: text(i.jobTitle)),
                Item(question: loc("How was the file delivered?"), answer: text(IncidentDetails.displayName(i.deliveryMethod))),
                Item(question: loc("What was the download or repository link?"), answer: text(i.downloadURL, defang: true)),
                Item(question: loc("When did they first make contact?"), answer: date(i.firstContact)),
                Item(question: loc("When was the file received?"), answer: date(i.fileReceived)),
            ]),
            Section(title: loc("Video or voice calls"), items: [
                Item(question: loc("Was there a video or voice call?"), answer: callAnswered ? (i.hadVideoCall ? loc("Yes") : loc("No")) : loc("No call recorded")),
                Item(question: loc("Which platform was the call on?"), answer: text(i.callPlatform)),
                Item(question: loc("Who appeared on the call, and how did they look or sound?"), answer: text(i.callParticipants)),
            ]),
            Section(title: loc("What happened"), items: [
                Item(question: loc("Did they run anything from the file (git, npm, opened it in an editor…)?"),
                     answer: ranAnswered ? (i.ranAnything ? loc("Yes") : loc("No")) : loc("No — or not stated")),
                Item(question: loc("What did they run, and when?"), answer: text(i.whatRan)),
                Item(question: loc("Was anything lost or accessed (money, crypto, accounts, data)?"), answer: text(i.losses)),
                Item(question: loc("Is there anything else the police should know?"),
                     answer: text([i.otherNotes, notes].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n"))),
                Item(question: loc("Which country do they live in?"), answer: i.country.map { ReportingRegion.region($0).name }),
            ]),
        ]
        if !i.hadVideoCall && i.callPlatform.isEmpty && i.callParticipants.isEmpty {
            sections[2] = Section(title: sections[2].title, items: [sections[2].items[0]])
        }
        return sections
    }
}
