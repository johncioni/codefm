import WebKit
import XCTest
@testable import CodeFM

final class YouTubeNavigationPolicyTests: XCTestCase {
    func test_initialPlayerDocumentIsAllowedOnlyForInitialMainFrameLoad() {
        for url in ["https://codefm.app", "https://codefm.app/", "https://codefm.app/player/",
                    "https://codefm.app/?other", "https://codefm.app/#other"] {
            XCTAssertEqual(policy(url, mainFrame: true, initialLoad: true), .allow)
            XCTAssertEqual(policy(url, mainFrame: true), .cancel)
            XCTAssertEqual(policy(url), .cancel)
        }
    }

    func test_googleAndAdDomainsAreAllowedOnlyInHTTPSSubframes() {
        for host in ["google.com", "consent.google.com", "accounts.google.com", "doubleclick.net", "googleads.g.doubleclick.net"] {
            let url = "https://" + host + "/frame"
            XCTAssertEqual(policy(url), .allow, url)
            XCTAssertEqual(policy("http://" + host + "/frame"), .cancel)
            for initialLoad in [false, true] {
                XCTAssertEqual(policy(url, mainFrame: true, initialLoad: initialLoad), .cancel)
            }
        }
    }

    func test_youtubeEmbedAndExplicitVideoDomainsAreAllowedInSubframes() {
        for url in ["https://www.youtube.com/embed/abcdefghijk", "https://youtube.com/embed/abcdefghijk",
                    "https://www.youtube-nocookie.com/embed/abcdefghijk", "https://youtube-nocookie.com/",
                    "https://rr1---sn-a5mekn6s.googlevideo.com/videoplayback", "https://googlevideo.com/"] {
            XCTAssertEqual(policy(url), .allow, url)
        }
    }

    func test_offListSubframesAndLookalikeHostsAreCancelled() {
        for url in ["https://example.com/", "https://notgoogle.com/", "https://notyoutube.com/",
                    "https://google.com.example.com/", "https://notdoubleclick.net/", "https://doubleclick.net.example.com/",
                    "https://youtube.com.example.com/", "https://notgooglevideo.com/",
                    "https://www.youtube.com@example.com/", "https://codefm.app/player"] {
            XCTAssertEqual(policy(url), .cancel, url)
        }
    }

    func test_otherMainFrameNavigationsAreCancelledEvenBeforeInitialLoad() {
        for url in ["https://youtube.com/", "https://www.youtube.com/embed/abcdefghijk", "https://example.com/",
                    "http://codefm.app/player", "https://codefm.app.example.com/", "https://sub.codefm.app/"] {
            for initialLoad in [false, true] {
                XCTAssertEqual(policy(url, mainFrame: true, initialLoad: initialLoad), .cancel, url)
            }
        }
    }

    func test_blankAndSrcdocDocumentsAreAllowedOnlyInSubframes() {
        for url in ["about:blank", "about:srcdoc"] {
            for initialLoad in [false, true] {
                XCTAssertEqual(policy(url, mainFrame: true, initialLoad: initialLoad), .cancel)
                XCTAssertEqual(policy(url, initialLoad: initialLoad), .allow)
            }
        }
        for url in ["about:config", "about:blank.example.com", "about:srcdoc/other"] {
            XCTAssertEqual(policy(url), .cancel, url)
        }
    }

    func test_missingURLsAndNonHTTPSSubframesAreCancelled() {
        XCTAssertEqual(YouTubeStreamSource.navigationPolicy(for: nil, isMainFrame: true, isInitialLoad: true), .cancel)
        XCTAssertEqual(YouTubeStreamSource.navigationPolicy(for: nil, isMainFrame: false, isInitialLoad: false), .cancel)
        for url in ["http://www.youtube.com/embed/abcdefghijk", "file:///youtube.com", "data:text/html,hello",
                    "javascript:void(0)", "blob:https://www.youtube.com/id"] {
            XCTAssertEqual(policy(url), .cancel, url)
        }
    }

    private func policy(_ url: String, mainFrame: Bool = false, initialLoad: Bool = false) -> WKNavigationActionPolicy {
        YouTubeStreamSource.navigationPolicy(for: URL(string: url), isMainFrame: mainFrame, isInitialLoad: initialLoad)
    }
}
