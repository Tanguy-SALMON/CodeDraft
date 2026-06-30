import XCTest
@testable import HostKit
import Foundation

final class OpenRouterTests: XCTestCase {

    struct ZZZInterceptor: OpenInterceptor {
        func intercept(_ url: URL) async -> OpenOutcome? {
            guard url.pathExtension == "zzz" else { return nil }
            let tmp = URL(fileURLWithPath: "/tmp/transformed.txt")
            return .openTransformed(temp: tmp, displayName: "Transformed", syntax: "text")
        }
    }

    struct AlwaysHandledInterceptor: OpenInterceptor {
        func intercept(_ url: URL) async -> OpenOutcome? { .handled }
    }

    func testMatchingInterceptorWins() async {
        let router = OpenRouter()
        router.add(ZZZInterceptor())
        let url = URL(fileURLWithPath: "/some/file.zzz")
        let outcome = await router.route(url)
        if case .openTransformed(_, let name, _) = outcome {
            XCTAssertEqual(name, "Transformed")
        } else {
            XCTFail("Expected openTransformed, got \(outcome)")
        }
    }

    func testFallsThrough() async {
        let router = OpenRouter()
        router.add(ZZZInterceptor())
        let url = URL(fileURLWithPath: "/some/file.swift")
        let outcome = await router.route(url)
        if case .openText(let u) = outcome {
            XCTAssertEqual(u, url)
        } else {
            XCTFail("Expected openText, got \(outcome)")
        }
    }

    func testNoInterceptors() async {
        let router = OpenRouter()
        let url = URL(fileURLWithPath: "/foo/bar.txt")
        let outcome = await router.route(url)
        if case .openText(let u) = outcome { XCTAssertEqual(u, url) }
        else { XCTFail("Expected openText") }
    }

    func testHandledInterceptor() async {
        let router = OpenRouter()
        router.add(AlwaysHandledInterceptor())
        let url = URL(fileURLWithPath: "/any/file.txt")
        let outcome = await router.route(url)
        if case .handled = outcome { /* ok */ } else { XCTFail("Expected handled") }
    }

    func testFirstInterceptorWins() async {
        let router = OpenRouter()
        router.add(AlwaysHandledInterceptor())
        router.add(ZZZInterceptor())
        let url = URL(fileURLWithPath: "/foo/file.zzz")
        let outcome = await router.route(url)
        if case .handled = outcome { /* first wins */ } else { XCTFail("Expected handled from first") }
    }
}
