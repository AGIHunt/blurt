import XCTest
@testable import BlurtCore

final class CloudSpeechKeysTests: XCTestCase {
    private let groq = "https://api.groq.com/openai/v1", openAI = "https://api.openai.com/v1"

    func testAKeyBelongsToOneService() {
        XCTAssertTrue(CloudSpeechKeys.sameService(groq, "https://API.groq.com:443/openai/v1/"))
        XCTAssertFalse(CloudSpeechKeys.sameService(groq, openAI))
        XCTAssertFalse(CloudSpeechKeys.sameService("https://a.example/v1", "http://a.example/v1"))      // now in the clear
        XCTAssertFalse(CloudSpeechKeys.sameService("http://192.168.1.20:8000/v1", "http://192.168.1.20:9000/v1"))
        XCTAssertFalse(CloudSpeechKeys.sameService("", ""))
        XCTAssertFalse(CloudSpeechKeys.sameService("https://api.openai.com.evil.example/v1", openAI))
    }

    func testRecordingsNeverMoveToAnotherCompany() {
        XCTAssertEqual(CloudSpeechKeys.source(own: groq, ownKey: true, openAI: openAI), .own)
        XCTAssertEqual(CloudSpeechKeys.source(own: groq, ownKey: false, openAI: openAI), .none)          // Groq's key removed
        XCTAssertEqual(CloudSpeechKeys.source(own: openAI, ownKey: false, openAI: openAI), .openAI)      // the same company
        XCTAssertEqual(CloudSpeechKeys.source(own: nil, ownKey: false, openAI: openAI), .openAI)
        XCTAssertEqual(CloudSpeechKeys.source(own: nil, ownKey: false, openAI: nil), .none)
    }

    func testWhereTheShellsKeysGo() {
        XCTAssertNil(CloudSpeechKeys.shellService(["BLURT_ASR_BASE_URL": groq, "GROQ_API_KEY": " "]))
        XCTAssertEqual(CloudSpeechKeys.shellService(["GROQ_API_KEY": "g"]), groq)
        XCTAssertEqual(CloudSpeechKeys.shellService(["GROQ_API_KEY": "g", "OPENAI_API_KEY": "o"]), openAI)
        XCTAssertEqual(CloudSpeechKeys.shellService(["BLURT_ASR_API_KEY": "k", "BLURT_ASR_BASE_URL": "https://a.example/v1"]), "https://a.example/v1")
    }

    func testTheCloudIsAskedAboutOnlyWhileNothingHears() {
        let r: [String: Any] = ["selected": "sensevoice-small", "ready": false, "cloud_ask": "qwen3-asr-flash"]
        XCTAssertEqual(DictationSpeechModels(r)?.cloudAsk, "qwen3-asr-flash")
        XCTAssertEqual(DictationSpeechModels(r)?.cloudAskJobs, ["dictation"])
        // dictation is on a cloud model by choice; the voice notes and recordings have none
        let rest = DictationSpeechModels(r.merging(["ready": true, "cloud_ask_jobs": ["note", "batch"]]) { $1 })
        XCTAssertEqual(rest?.cloudAskJobs, ["note", "batch"])
        XCTAssertNil(DictationSpeechModels(r.merging(["cloud_ask": NSNull()]) { $1 })?.cloudAsk)
    }
}
