import Foundation
import Testing
@testable import Norish

@MainActor
struct ProviderSignInTests {
    /// What a Norish 0.27 server redirects to after an OIDC sign-in (values shortened).
    let callback = URL(string: "norish:///?cookie=better-auth.state%3D%3B+Max-Age%3D0%3B+Path%3D%2F%3B+HttpOnly%3B+SameSite%3DLax%2C+better-auth.session_token%3DsBlw82q.Abc%252F%3D%3B+Max-Age%3D604800%3B+Path%3D%2F%3B+HttpOnly%3B+SameSite%3DLax")!

    @Test func keepsOnlyTheLiveSessionCookie() throws {
        let raw = try #require(ProviderSignIn.formQuery(callback).first { $0.name == "cookie" }?.value)
        #expect(ProviderSignIn.cookieHeader(fromSetCookie: raw) == "better-auth.session_token=sBlw82q.Abc%2F=")
    }

    @Test func commasInExpiresDoNotSplitCookies() {
        let header = "a=1; Expires=Wed, 09 Jun 2027 10:18:14 GMT; Path=/, b=2; HttpOnly"
        #expect(ProviderSignIn.cookieHeader(fromSetCookie: header) == "a=1; b=2")
    }

    @Test func errorsComeBackInTheQuery() {
        let url = URL(string: "norish:///?error=REGISTRATION_IS_CURRENTLY_DISABLED")!
        #expect(ProviderSignIn.formQuery(url).first?.value == "REGISTRATION_IS_CURRENTLY_DISABLED")
    }
}
