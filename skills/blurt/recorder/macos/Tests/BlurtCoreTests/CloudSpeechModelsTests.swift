import XCTest
@testable import BlurtCore

final class CloudSpeechModelsTests: XCTestCase {
    private let groq = "https://api.groq.com/openai/v1", openAI = "https://api.openai.com/v1"

    func testAnIdNamesItsServiceAndModel() {
        let id = CloudSpeechModels.id(service: "custom-1", model: "org/asr:v2")
        XCTAssertEqual(id, "cloud:custom-1:org/asr:v2")
        XCTAssertEqual(CloudSpeechModels.parts(id)?.service, "custom-1")
        XCTAssertEqual(CloudSpeechModels.parts(id)?.model, "org/asr:v2")
        for bad in [nil, "", "openai-compatible", "cloud:", "cloud:groq", "cloud:groq:", "cloud::m", "cloud:groq: "] { XCTAssertNil(CloudSpeechModels.parts(bad)) }
        XCTAssertEqual(ModelCatalog.name(id, live: nil, catalog: [:]), "org/asr:v2")
    }

    func testTheMenuListsAServicesDefaultAndWhatWasAdded() {
        var s = CloudService(id: "openai", preset: "openai")
        XCTAssertEqual(CloudSpeechModels.listed(s), ["gpt-transcribe"])
        s.add("whisper-1", for: .speech); s.add("gpt-transcribe", for: .speech); s.add("gpt-5.6", for: .polish)
        XCTAssertEqual(CloudSpeechModels.listed(s), ["gpt-transcribe", "whisper-1"])
        // through a relay: only what was added
        s.baseURL = "https://relay.example/v1"
        XCTAssertEqual(CloudSpeechModels.listed(s), ["whisper-1", "gpt-transcribe"])
        XCTAssertEqual(CloudSpeechModels.listed(CloudService(id: "dashscope", preset: "dashscope", models: ["speech": ["x"]])), [])
        XCTAssertEqual(CloudSpeechModels.listed(CloudService(id: "anthropic", preset: "anthropic", models: ["speech": ["x"]])), [])
    }

    func testAddedModelsAreKeptInTheSetup() {
        var s = CloudService(id: "groq", preset: "groq")
        XCTAssertNil(s.json["models"])
        for m in ["a", "b", "c", "d", "e", "f", "b"] { s.add(m, for: .speech) }
        XCTAssertEqual(s.added(.speech), ["c", "d", "e", "f", "b"])
        XCTAssertEqual(CloudSetup(json: CloudSetup(services: [s]).json).services, [s])
    }

    func testTheAddWindowOffersWhatTheJobCanUse() {
        let speech = CloudServiceUse.offered(for: .speech, measured: ["dashscope", "volcengine-speech"], taken: [])
        XCTAssertEqual(speech.map(\.id), ["dashscope", "volcengine-speech", "openai", "groq", "custom-openai"])
        XCTAssertEqual(CloudServiceUse.offered(for: .speech, measured: ["dashscope", "volcengine-speech"], taken: ["dashscope", "openai"]).map(\.id),
                       ["volcengine-speech", "groq", "custom-openai"])
        let polish = CloudServiceUse.offered(for: .polish, measured: ["dashscope", "deepseek"], taken: []).map(\.id)
        XCTAssertEqual(Array(polish.prefix(2)), ["dashscope", "deepseek"])
        XCTAssertFalse(polish.contains("volcengine-speech"))
        XCTAssertEqual(Array(polish.suffix(2)), ["custom-openai", "custom-anthropic"])
    }

    func testAKeyAddedForOneJobMovesNoOther() {
        let list = CuratedList(updated: "2026-12-31", jobs: [
            .polish: [CuratedOption(service: "dashscope", model: "m", name: "M", measured: "2026-10-31")],
            .translate: [CuratedOption(service: "deepseek", model: "d", name: "D", measured: "2026-10-31")]])
        let deepseek = CloudService(id: "deepseek", preset: "deepseek"), studio = CloudService(id: "dashscope", preset: "dashscope")
        func jobs(_ added: CloudService, except j: CloudJob?, connected: [CloudService] = []) -> [CloudJob: CloudJobChoice] {
            CuratedPin.others(CloudSetup(services: connected), adding: added, except: j, connected: connected, list: list).jobs
        }
        XCTAssertEqual(jobs(studio, except: nil, connected: [deepseek]), [.polish: .local])
        // on another service now: by name, so it doesn't move once that one is gone
        XCTAssertEqual(jobs(CloudService(id: "deepseek-2", preset: "deepseek"), except: nil, connected: [deepseek]), [.translate: .cloud(service: "deepseek", model: "")])
        XCTAssertEqual(jobs(studio, except: .polish), [:])
        // a service no job on Automatic would take: they stay on Automatic, for the next one
        XCTAssertEqual(jobs(CloudService(id: "openai", preset: "openai"), except: nil), [:])
    }

    /// Kept on this Mac by Blurt, not by the user: a service added for everything takes the job up, and it is kept in the file.
    func testAServiceAddedForEverythingTakesUpTheKeptJobs() {
        let studio = CloudService(id: "dashscope", preset: "dashscope", region: .china), deepseek = CloudService(id: "deepseek", preset: "deepseek")
        let list = CuratedList(updated: "2026-12-31", jobs: [.polish: ["dashscope", "deepseek"].map {
            CuratedOption(service: $0, model: "m", name: "M", measured: "2026-10-31") }])
        var kept = CuratedPin.others(CloudSetup(), adding: studio, except: nil, connected: [], list: list)
        XCTAssertEqual(kept.jobs[.polish], .local)
        XCTAssertTrue(kept.pinned.contains(.polish))
        kept = CloudSetup(json: kept.json)
        XCTAssertTrue(kept.pinned.contains(.polish))
        XCTAssertEqual(CuratedPin.lift(kept, adding: deepseek, list: list).jobs[.polish], .cloud(service: "deepseek", model: ""))
        XCTAssertEqual(CuratedPin.taken(kept, by: deepseek, connected: [studio], list: list), [.polish])
        // on Model Studio by Automatic already: DeepSeek beside it gets nothing
        XCTAssertEqual(CuratedPin.taken(CloudSetup(services: [studio]), by: deepseek, connected: [studio], list: list), [])
        // the user's own "on this Mac" stays
        let mine = CloudSetup(jobs: [.polish: .local])
        XCTAssertEqual(CuratedPin.lift(mine, adding: deepseek, list: list), mine)
    }

    // MARK: the move of the speech-only connection

    private func plan(_ own: (String, String)?, same: Set<String> = [], openAI o: CloudService? = nil, inUse: Bool = true, services: [CloudService] = []) -> CloudSpeechMove.Plan? {
        CloudSpeechMove.plan(own: own.map { (base: $0.0, model: $0.1) }, sameKey: { same.contains($0.id) }, openAI: o, openAIModel: "gpt-transcribe",
                             inUse: inUse, setup: CloudSetup(services: services))
    }

    func testTheOldConnectionBecomesAService() {
        XCTAssertEqual(plan((groq, "whisper-large-v3")), .init(service: CloudService(id: "groq", preset: "groq"), model: "whisper-large-v3", new: true))
        XCTAssertEqual(plan((openAI, "whisper-1")), .init(service: CloudService(id: "openai", preset: "openai"), model: "whisper-1", new: true))
        let relay = "https://relay.example/v1"
        XCTAssertEqual(plan((relay, "m")), .init(service: CloudService(id: "custom-1", preset: "custom-openai", baseURL: relay), model: "m", new: true))
        // the same service with the same key is that one; with another key both stay
        let mine = CloudService(id: "openai", preset: "openai")
        XCTAssertEqual(plan((openAI, "whisper-1"), same: ["openai"], services: [mine]), .init(service: mine, model: "whisper-1", new: false))
        XCTAssertEqual(plan((openAI, "whisper-1"), services: [mine])?.service, CloudService(id: "custom-1", preset: "custom-openai", baseURL: openAI))
        XCTAssertNil(plan((relay, "")))
    }

    func testSpeechOnTheConnectedOpenAIStaysThere() {
        let o = CloudService(id: "openai", preset: "openai")
        XCTAssertEqual(plan(nil, openAI: o, services: [o]), .init(service: o, model: "gpt-transcribe", new: false))
        XCTAssertNil(plan(nil, openAI: o, inUse: false, services: [o]))
        XCTAssertNil(plan(nil, services: []))       // the shell's key: nothing of the app's to move
    }
}
