import Foundation

/// Every hook git knows about, with when it runs in plain words.
/// Source: `git help hooks` (githooks(5)).
public enum HookCatalog {
    public static let triggers: [String: String] = [
        "applypatch-msg": loc("git am — when you apply a patch from an email"),
        "pre-applypatch": loc("git am — after a patch is applied, before it is committed"),
        "post-applypatch": loc("git am — after a patch is applied and committed"),
        "pre-commit": loc("every git commit, before the commit is made"),
        "pre-merge-commit": loc("git merge, before an automatic merge commit"),
        "prepare-commit-msg": loc("every git commit, before the message editor opens"),
        "commit-msg": loc("every git commit, after you write the message"),
        "post-commit": loc("after every git commit"),
        "pre-rebase": loc("git rebase, before it starts"),
        "post-checkout": loc("git checkout, git switch and git clone — as soon as files are checked out"),
        "post-merge": loc("git pull and git merge"),
        "pre-push": loc("git push, before anything is sent"),
        "pre-receive": loc("server side: when someone pushes to this repository"),
        "update": loc("server side: when someone pushes to this repository (once per branch)"),
        "proc-receive": loc("server side: when someone pushes to this repository"),
        "post-receive": loc("server side: after someone pushes to this repository"),
        "post-update": loc("server side: after someone pushes to this repository"),
        "reference-transaction": loc("whenever a branch or tag changes — almost every git command"),
        "push-to-checkout": loc("server side: when someone pushes to a checked-out branch"),
        "pre-auto-gc": loc("git gc --auto, which git starts by itself during everyday commands"),
        "post-rewrite": loc("git commit --amend and git rebase"),
        "sendemail-validate": loc("git send-email"),
        "fsmonitor-watchman": loc("git status and most other commands, when core.fsmonitor is set"),
        "p4-changelist": loc("git p4 submit"),
        "p4-prepare-changelist": loc("git p4 submit"),
        "p4-post-changelist": loc("git p4 submit"),
        "p4-pre-submit": loc("git p4 submit"),
        "post-index-change": loc("whenever the index is written — git add, git status, git checkout"),
    ]

    public static var allNames: [String] { triggers.keys.sorted() }

    public static func trigger(for name: String) -> String? { triggers[name] }
}
