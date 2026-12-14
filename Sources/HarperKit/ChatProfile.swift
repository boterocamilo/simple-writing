import Foundation

/// Nogrammerly's chat profile for Harper: rules switched off because they fight casual messaging, and the
/// shorthand Harper should accept as words. All 63 rule names still exist in harper-core 3.4.0 (S1 drift check).
public enum ChatProfile {
    public static let disabledRules: [String] = [
        "OrthographicConsistency", "AsFarAsICanTell", "AsFarAsIKnow", "AsIUnderstandIt",
        "BeRightBack", "ByTheWay", "ExpandAlgorithm", "ExpandAlloc",
        "ExpandArgument", "ExpandBecause", "ExpandConfiguration", "ExpandControl",
        "ExpandCoordinate", "ExpandDecl", "ExpandDependencies", "ExpandDereference",
        "ExpandDirectory", "ExpandFavourite", "ExpandForward", "ExpandGovt",
        "ExpandIme", "ExpandLegitimate", "ExpandMemoryShorthands", "ExpandMinimum",
        "ExpandNotification", "ExpandParameter", "ExpandPeople", "ExpandPerformance",
        "ExpandPointer", "ExpandPreference", "ExpandPrevious", "ExpandStandardInputAndOutput",
        "ExpandThough", "ExpandThrough", "ExpandTimeShorthands", "ExpandVulnerability",
        "ExpandWith", "ExpandWithout", "ExplainLikeImFive", "ForWhatItsWorth",
        "ForYourInformation", "Gonna", "Gotta", "IDontKnow",
        "IfIRecallCorrectly", "IfIUnderstandCorrectly", "IfYouKnowYouKnow", "InCaseYouMissedIt",
        "InMyHumbleOpinion", "InMyOpinion", "InRealLife", "LetMeKnow",
        "NeverMind", "OhMyGod", "OkToOkay", "OnTheOtherHand",
        "OutOfTheBox", "PleaseTakeALook", "Really", "TalkToYouLater",
        "ToBeFair", "ToBeHonest", "Wanna"
    ]

    public static let extraWords: [String] = [
        "afaik", "afk", "asap", "bc", "brb", "btw", "dm", "dms",
        "eod", "eow", "fwiw", "fyi", "gm", "gn", "idk", "iirc",
        "ikr", "imho", "imo", "irl", "jk", "lgtm", "lmao", "lmk",
        "lol", "nbd", "np", "nvm", "ofc", "omw", "ooo", "pls",
        "plz", "ptal", "rn", "smh", "tbh", "thx", "tmr", "tmrw",
        "ttyl", "ty", "tysm", "wfh", "wip", "ok", "thu", "thurs",
        "tues", "esp"
    ]

    /// The shorthand as a lowercase set, for filters that sit outside Harper (the system speller).
    public static let wordSet: Set<String> = Set(extraWords)
}
