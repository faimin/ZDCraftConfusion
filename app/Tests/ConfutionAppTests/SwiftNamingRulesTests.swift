import Testing
@testable import ConfutionApp

@Test func swiftNamingUsesReferenceStrategiesAndPreservesPrefixVerbatim() {
    let cases = [
        ("ios_standard", "UserController"),
        ("ios_descriptive", "SmartUserController"),
        ("professional", "DataManager"),
        ("mvvm_style", "UserViewModel"),
        ("creative", "TigerController"),
        ("simple", "DataHelper")
    ]
    for (strategy, expected) in cases {
        #expect(SwiftNamingRules.generatedName(prefix: "ZD", strategy: strategy, randomIndex: { _ in 0 }, randomUnit: { 0 }) == "ZD" + expected)
    }
}

@Test func swiftNamingDescriptiveUsesHalfChanceAndOptionalSuffixBoundary() {
    #expect(SwiftNamingRules.generatedName(strategy: "ios_descriptive", randomIndex: { _ in 0 }, randomUnit: { 0.5 }) == "UserController")
    var units = [0.0, 0.7].makeIterator()
    #expect(SwiftNamingRules.generatedName(strategy: "ios_descriptive", randomIndex: { _ in 0 }, randomUnit: { units.next()! }) == "SmartUser")
}

@Test func swiftNamingProfessionalUsesNounOrSuffixRatherThanThreeWords() {
    #expect(SwiftNamingRules.generatedName(strategy: "professional", randomIndex: { _ in 0 }, randomUnit: { 0.5 }) == "DataController")
    #expect(SwiftNamingRules.generatedName(strategy: "professional", randomIndex: { _ in 0 }, randomUnit: { 0.49 }) == "DataManager")
}

@Test func swiftNamingCreativeCanChooseColorsAndKeepsSuffixInternalCapitals() {
    var indices = [42, 1].makeIterator()
    #expect(SwiftNamingRules.generatedName(strategy: "creative", randomIndex: { _ in indices.next()! }) == "RedViewController")
    var domainIndices = [44, 1].makeIterator()
    #expect(SwiftNamingRules.generatedName(strategy: "ios_standard", randomIndex: { _ in domainIndices.next()! }) == "ApiViewController")
}

@Test func swiftNamingMixedUsesAllSixOriginalWeightedIntervals() {
    let cases = [(0, "UserController"), (34, "UserController"), (35, "Aaaaaaaaa"), (59, "Aaaaaaaaa"),
                 (60, "SmartUserController"), (74, "SmartUserController"), (75, "DataManager"), (89, "DataManager"),
                 (90, "DataHelper"), (96, "DataHelper"), (97, "TigerController"), (99, "TigerController")]
    for (ticket, expected) in cases {
        var first = true
        #expect(SwiftNamingRules.generatedName(strategy: "mixed", randomIndex: { _ in
            defer { first = false }
            return first ? ticket : 0
        }, randomUnit: { 0 }) == expected)
    }
}

@Test func swiftNamingAcceptsDisplayNamesAndFallsBackToMixedForUnknownStrategy() {
    #expect(SwiftNamingRules.generatedName(strategy: "简洁风格", randomIndex: { _ in 0 }) == "DataHelper")
    #expect(SwiftNamingRules.generatedName(strategy: "missing", randomIndex: { _ in 0 }) == "UserController")
}

@Test func swiftNamingUnavailableVocabularyFallsBackToUppercaseAndEightASCIILetters() {
    var lists = SwiftNamingRules.WordLists.builtIn
    lists.businessDomains = []
    lists.nouns = []
    lists.adjectives = []
    #expect(SwiftNamingRules.generatedName(prefix: "zd_", strategy: "ios_standard", wordLists: lists, randomIndex: { _ in 0 }) == "zd_Aaaaaaaaa")
    lists.techTerms = []
    #expect(SwiftNamingRules.generatedName(strategy: "simple", wordLists: lists, randomIndex: { _ in 0 }) == "DataHelper")
    lists.animals = []
    lists.colors = []
    #expect(SwiftNamingRules.generatedName(strategy: "creative", wordLists: lists, randomIndex: { _ in 0 }) == "Aaaaaaaaa")
}

@Test func swiftNamingMissingDomainVocabularyUsesLegacyNounAdjectiveCombination() {
    var lists = SwiftNamingRules.WordLists.builtIn
    lists.businessDomains = []
    #expect(SwiftNamingRules.generatedName(strategy: "ios_standard", wordLists: lists, randomIndex: { _ in 0 }) == "ManagerSmart")
}

@Test func swiftNamingMissingOptionalVocabularyUsesOriginalHandlerAndDescriptiveFallbacks() {
    var lists = SwiftNamingRules.WordLists.builtIn
    lists.iosSuffixes = []
    lists.nouns = []
    #expect(SwiftNamingRules.generatedName(strategy: "professional", wordLists: lists, randomIndex: { _ in 0 }, randomUnit: { 0 }) == "DataHandler")
    #expect(SwiftNamingRules.generatedName(strategy: "creative", wordLists: lists, randomIndex: { _ in 0 }) == "TigerHandler")
    #expect(SwiftNamingRules.generatedName(strategy: "ios_descriptive", wordLists: lists, randomIndex: { _ in 0 }, randomUnit: { 0 }) == "SmartUser")
}

@Test func swiftNamingMissingTechnicalOrCreativeVocabularyUsesDomainStyle() {
    var lists = SwiftNamingRules.WordLists.builtIn
    lists.techTerms = []
    lists.animals = []
    lists.colors = []
    #expect(SwiftNamingRules.generatedName(strategy: "professional", wordLists: lists, randomIndex: { _ in 0 }) == "UserController")
    #expect(SwiftNamingRules.generatedName(strategy: "creative", wordLists: lists, randomIndex: { _ in 0 }) == "UserController")
}

@Test func swiftNamingMVVMSuffixPoolUsesSixConfiguredChoicesAndSimpleKeepsCleaner() {
    var indices = [0, 5].makeIterator()
    #expect(SwiftNamingRules.generatedName(strategy: "mvvm_style", randomIndex: { _ in indices.next()! }) == "UserCoordinator")
    var simpleIndices = [0, 11].makeIterator()
    #expect(SwiftNamingRules.generatedName(strategy: "simple", randomIndex: { _ in simpleIndices.next()! }) == "DataCleaner")
}
