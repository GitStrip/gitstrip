import Foundation

/// Every hook git knows about, with when it runs in plain words.
/// Source: `git help hooks` (githooks(5)).
public enum HookCatalog {
    public static let triggers: [String: String] = [
        "applypatch-msg": "git am — when you apply a patch from an email",
        "pre-applypatch": "git am — after a patch is applied, before it is committed",
        "post-applypatch": "git am — after a patch is applied and committed",
        "pre-commit": "every git commit, before the commit is made",
        "pre-merge-commit": "git merge, before an automatic merge commit",
        "prepare-commit-msg": "every git commit, before the message editor opens",
        "commit-msg": "every git commit, after you write the message",
        "post-commit": "after every git commit",
        "pre-rebase": "git rebase, before it starts",
        "post-checkout": "git checkout, git switch and git clone — as soon as files are checked out",
        "post-merge": "git pull and git merge",
        "pre-push": "git push, before anything is sent",
        "pre-receive": "server side: when someone pushes to this repository",
        "update": "server side: when someone pushes to this repository (once per branch)",
        "proc-receive": "server side: when someone pushes to this repository",
        "post-receive": "server side: after someone pushes to this repository",
        "post-update": "server side: after someone pushes to this repository",
        "reference-transaction": "whenever a branch or tag changes — almost every git command",
        "push-to-checkout": "server side: when someone pushes to a checked-out branch",
        "pre-auto-gc": "git gc --auto, which git starts by itself during everyday commands",
        "post-rewrite": "git commit --amend and git rebase",
        "sendemail-validate": "git send-email",
        "fsmonitor-watchman": "git status and most other commands, when core.fsmonitor is set",
        "p4-changelist": "git p4 submit",
        "p4-prepare-changelist": "git p4 submit",
        "p4-post-changelist": "git p4 submit",
        "p4-pre-submit": "git p4 submit",
        "post-index-change": "whenever the index is written — git add, git status, git checkout",
    ]

    public static var allNames: [String] { triggers.keys.sorted() }

    public static func trigger(for name: String) -> String? { triggers[name] }
}
