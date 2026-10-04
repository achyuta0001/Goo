import XCTest
@testable import GooCore

final class ModelCatalogTests: XCTestCase {
    private let id = UUID(uuidString: "0c1381ea-1504-4696-8173-f6f264cf7954")!

    private func fixtureModels() throws -> [CLIModel] {
        try XCTUnwrap(ModelCatalog.parse(line: ModelCatalogFixture.line))
    }

    private func freshSettings() -> Settings {
        Settings(defaults: UserDefaults(suiteName: "goo.tests.\(UUID().uuidString)")!)
    }

    // MARK: Parsing

    func testParsesTheRealReply() throws {
        let models = try fixtureModels()
        XCTAssertEqual(models.first?.value, "default")
        XCTAssertEqual(models.first?.displayName, "Default (recommended)")
        XCTAssertEqual(models.first?.resolvedModel, "claude-opus-5-5")
        XCTAssertTrue(models.map(\.value).contains("claude-fable-5-1"))
        XCTAssertTrue(models.map(\.value).contains("sonnet"))
    }

    func testOtherLinesAreNotModelLists() {
        XCTAssertNil(ModelCatalog.parse(line: #"{"type":"system","subtype":"init"}"#))
        XCTAssertNil(ModelCatalog.parse(line: "not json control_response"))
        XCTAssertNil(ModelCatalog.parse(line: #"{"type":"control_response","response":{"response":{"models":[]}}}"#))
    }

    func testHaikuHasNoEffortAndOpus46LacksXhigh() throws {
        let catalog = ModelCatalog(models: try fixtureModels())
        XCTAssertEqual(catalog.effortLevels(for: "haiku"), [])
        XCTAssertEqual(catalog.effortLevels(for: "claude-opus-4-6"), ["low", "medium", "high", "max"])
        XCTAssertEqual(catalog.effortLevels(for: "sonnet"), ["low", "medium", "high", "xhigh", "max"])
        // Unlisted: every level, so an old stored model keeps its --effort.
        XCTAssertEqual(catalog.effortLevels(for: "no-such-model"), ["low", "medium", "high", "xhigh", "max"])
    }

    func testAMissingSupportsEffortMeansNone() {
        let model = CLIModel(value: "x", displayName: "X", supportedEffortLevels: ["low"])
        XCTAssertEqual(model.effortLevels, [])
    }

    // MARK: Cache and fallback

    func testTheCacheRoundTrips() throws {
        let catalog = ModelCatalog(models: try fixtureModels(), fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try XCTUnwrap(catalog.encoded())
        XCTAssertEqual(ModelCatalog.decode(data), catalog)
        XCTAssertNil(ModelCatalog.decode(Data("junk".utf8)))
    }

    func testSettingsFallBackUntilSomethingIsCached() throws {
        let settings = freshSettings()
        XCTAssertEqual(settings.modelCatalog, .fallback)
        XCTAssertEqual(ModelCatalog.fallback.models.map(\.value),
                       ["default", "sonnet", "opus", "haiku", "fable"])
        let fetched = ModelCatalog(models: try fixtureModels(), fetchedAt: Date())
        settings.modelCatalog = fetched
        XCTAssertEqual(settings.modelCatalog.models, fetched.models)
    }

    // MARK: Choosing

    func testAStoredModelTheCLIDoesNotOfferIsKeptAndLabelled() throws {
        let catalog = ModelCatalog(models: try fixtureModels())
        let options = catalog.options(including: "claude-retired-1")
        XCTAssertEqual(options.last?.value, "claude-retired-1")
        XCTAssertEqual(options.last?.displayName, "claude-retired-1 (not offered by this Claude Code)")
        XCTAssertEqual(catalog.options(including: "sonnet").count, catalog.models.count)
    }

    func testOldStoredModelsAndEffortsStillWork() {
        let defaults = UserDefaults(suiteName: "goo.tests.\(UUID().uuidString)")!
        defaults.set("opus", forKey: "goo.model")
        defaults.set("high", forKey: "goo.effort")
        let settings = Settings(defaults: defaults)
        XCTAssertEqual(settings.model, "opus")
        XCTAssertEqual(settings.effort, "high")
        XCTAssertEqual(settings.assistantChoice, .init(model: "opus", effort: "high"))
    }

    func testEffortClampsToTheNearestSupportedLevelAndPrefersLower() {
        let levels = ["low", "medium", "high", "max"]
        XCTAssertEqual(ModelCatalog.clamp("high", to: levels), "high")
        XCTAssertEqual(ModelCatalog.clamp("xhigh", to: levels), "high")
        XCTAssertEqual(ModelCatalog.clamp("low", to: ["medium", "high"]), "medium")
        XCTAssertEqual(ModelCatalog.clamp("nonsense", to: levels), "medium")
        XCTAssertNil(ModelCatalog.clamp("high", to: []))
    }

    func testClampingForTheCLIKeepsTheStoredPreference() throws {
        let settings = freshSettings()
        settings.modelCatalog = ModelCatalog(models: try fixtureModels(), fetchedAt: Date())
        settings.model = "claude-opus-4-6"
        settings.effort = "xhigh"
        XCTAssertEqual(settings.assistantChoice.effort, "high")
        XCTAssertEqual(settings.effort, "xhigh")
    }

    func testAModelWithoutEffortGetsNone() throws {
        let catalog = ModelCatalog(models: try fixtureModels())
        XCTAssertEqual(catalog.choice(model: "haiku", effort: "high"), .init(model: "haiku", effort: nil))
    }

    func testAgentsFollowTheAssistantUnlessTold() throws {
        let catalog = ModelCatalog(models: try fixtureModels())
        XCTAssertEqual(
            catalog.agentChoice(assistantModel: "sonnet", assistantEffort: "low",
                                agentModel: "", agentEffort: ""),
            .init(model: "sonnet", effort: "low"))
        XCTAssertEqual(
            catalog.agentChoice(assistantModel: "sonnet", assistantEffort: "low",
                                agentModel: "opus", agentEffort: "max"),
            .init(model: "opus", effort: "max"))
        // The assistant's effort, carried to an agent model that takes none.
        XCTAssertEqual(
            catalog.agentChoice(assistantModel: "sonnet", assistantEffort: "low",
                                agentModel: "haiku", agentEffort: ""),
            .init(model: "haiku", effort: nil))
    }

    // MARK: Agent arguments

}
