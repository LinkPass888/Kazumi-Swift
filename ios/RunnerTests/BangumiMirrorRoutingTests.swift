import Foundation
import Testing
@testable import Runner

/// 详情页与其它公开接口的镜像路由规则（对应上游 `BangumiClient._route`）。
struct BangumiMirrorRoutingTests {
    private func url(_ text: String) throws -> URL {
        try #require(URL(string: text))
    }

    @Test("镜像开启时详情页公开接口改写为 api.kazumi.fyi")
    func detailEndpointsUseMirror() throws {
        let cases = [
            "https://next.bgm.tv/p1/subjects/123",
            "https://api.bgm.tv/v0/subjects/123",
            "https://api.bgm.tv/v0/subjects/123/subjects",
            "https://api.bgm.tv/v0/subjects/123/characters",
            "https://api.bgm.tv/v0/subjects/123/persons",
            "https://api.bgm.tv/v0/episodes?subject_id=123&offset=0&limit=100",
            "https://next.bgm.tv/p1/calendar",
        ]
        for text in cases {
            let source = try url(text)
            let routed = BangumiAPI.mirrorRoutedURL(
                source,
                method: "GET",
                requiresAuth: false,
                acceleration: .mirror
            )
            #expect(routed.host == "api.kazumi.fyi")
            let routedComponents = URLComponents(url: routed, resolvingAgainstBaseURL: false)
            let sourceComponents = URLComponents(url: source, resolvingAgainstBaseURL: false)
            #expect(routedComponents?.percentEncodedPath == sourceComponents?.percentEncodedPath)
            #expect(routedComponents?.percentEncodedQuery == sourceComponents?.percentEncodedQuery)
        }
    }

    @Test("带令牌的请求保持直连")
    func authenticatedRequestsStayDirect() throws {
        let source = try url("https://api.bgm.tv/v0/users/me/collections?subject_type=2")
        let routed = BangumiAPI.mirrorRoutedURL(
            source,
            method: "GET",
            requiresAuth: true,
            acceleration: .mirror
        )
        #expect(routed == source)
    }

    @Test("需要 Kazumi AppId 的搜索与评论接口保持直连")
    func appIDProtectedEndpointsStayDirect() throws {
        let cases: [(method: String, url: String)] = [
            ("POST", "https://api.bgm.tv/v0/search/subjects?limit=20&offset=0"),
            ("GET", "https://next.bgm.tv/p1/subjects/123/comments?limit=20&offset=0"),
            ("GET", "https://next.bgm.tv/p1/episodes/456/comments"),
            ("GET", "https://next.bgm.tv/p1/characters/789/comments"),
        ]
        for item in cases {
            let source = try url(item.url)
            let routed = BangumiAPI.mirrorRoutedURL(
                source,
                method: item.method,
                requiresAuth: false,
                acceleration: .mirror
            )
            #expect(routed == source)
            #expect(BangumiAPI.requiresKazumiAppID(method: item.method, path: source.path))
        }
    }

    @Test("镜像关闭时所有接口保持直连")
    func directModeKeepsOfficialHosts() throws {
        let source = try url("https://api.bgm.tv/v0/subjects/123")
        let routed = BangumiAPI.mirrorRoutedURL(
            source,
            method: "GET",
            requiresAuth: false,
            acceleration: .direct
        )
        #expect(routed == source)
    }

    @Test("非官方公开域不会被镜像改写")
    func nonPublicHostsStayDirect() throws {
        let source = try url("https://api.kazumi.fyi/kazumi/v1/popular/subjects?limit=10")
        let routed = BangumiAPI.mirrorRoutedURL(
            source,
            method: "GET",
            requiresAuth: false,
            acceleration: .mirror
        )
        #expect(routed == source)
    }

    @Test("搜索与评论以外的接口不需要 Kazumi AppId")
    func unprotectedPathsDoNotRequireAppID() {
        #expect(!BangumiAPI.requiresKazumiAppID(method: "GET", path: "/p1/subjects/123"))
        #expect(!BangumiAPI.requiresKazumiAppID(method: "GET", path: "/v0/episodes"))
        #expect(!BangumiAPI.requiresKazumiAppID(method: "POST", path: "/v0/users/-/collections/123"))
    }
}
