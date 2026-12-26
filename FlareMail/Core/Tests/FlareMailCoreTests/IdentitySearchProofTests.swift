#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Frozen synthetic #71 exchange. No signing secret or actual session.
private actor IdentityProofFixture {
    // Frozen synthetic Web response, with the repeated fields factored out.
    private static let cursor = "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5Ijoic3ViamVjdDpcImFsZXJ0XCIiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjp7ImtpbmQiOiJkb21haW4iLCJpZCI6InpvbmUifSwiZGVsaXZlcnlTdGF0dXMiOm51bGwsImxhYmVsSWQiOm51bGwsInRpbWVzdGFtcCI6IjIwMjYtMDgtMTRUMTM6MDA6MDAuMDAwWiIsImlkIjoiZW1haWw6cmVjZW50LTAwMSIsImVudGl0eUtpbmQiOiJpbmJvdW5kIiwibWFjIjoibHZGLTM4R0lIMDRrbE9JUG9Tb0dGN1R2NWkyMXVjMUplLTVMcGhlNDA3VSJ9"
    private static let widenedCursor = "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5Ijoic3ViamVjdDpcImFsZXJ0XCIiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjpudWxsLCJkZWxpdmVyeVN0YXR1cyI6bnVsbCwibGFiZWxJZCI6bnVsbCwidGltZXN0YW1wIjoiMjAyNi0wOC0xNFQxMzowMDowMC4wMDBaIiwiaWQiOiJlbWFpbDpyZWNlbnQtMDAxIiwiZW50aXR5S2luZCI6ImluYm91bmQiLCJtYWMiOiJsdkYtMzhHSUgwNGtsT0lQb1NvR0Y3VHY1aTIxdWMxSmUtNUxwaGU0MDdVIn0"
    private static let signatures = [
        "sp1.1700000300.BjxaNTOmIRjAw2xX1svbPLxxAE-89JTzvpcvwG90TwE.FfgbiwUWtG1AQxn6vT7DKN3LTLsbo31R9Mro2VLhAEA",
        "sp1.1700000300.VB16QKwmz4gKYLUE1vpPapXgESuEWonHw4MSLCVf7oo.HrHuf7aVGm0vo_B-srqUAYIpVbU4PufsUCTC365Ee5g",
        "sp1.1700000300.cXEGpEldGptI-jxBLQQBRADKA_tQy2D5F-HWniZNlsg.y72wjFKtH5GMHBlYDxbuH0GWEr-3Mljd0PO_u0gnQ8Q",
        "sp1.1700000300.I0HgEnQ5kYD7jC88WbS8AoW2gwGKLaDtUIXxJ5KvY-E.a-KJDprxNz7YA5j4R3k9a4CL2K1rv-xcyRsMrPlPok0",
        "sp1.1700000300.3r3UF9_8qLD-QTPx5YcxKp4RvManY6voErm1xzYLVj0.6izDTiHFDWb32gAA5fGNAl52Q60DkffZV9dFi6HQbMA",
        "sp1.1700000300.aQHErc6MjcGQHkjyGo2NrEta1lB2ymTGKRv9KhVGCYM.f_v4hwzqHoY6qMX1B85Zhjqw8cpQd0aKWup1NfMPbUg",
        "sp1.1700000300.MFJONjhUwuWOXqW3QOG1ixQrTYTcpKHJp7o4DOenR3o.sHl__4J7LeU9eOWQyNTBK0wqKO3jkRXaTtQiY8hKdT4",
        "sp1.1700000300.10H1rTwm6wvGTqorHSOhavKOA2cOAZb2RBiyRrycWKs.w_7y0PFonDIUxAdFbbzCV6zQgeEv6QyKryea3BKcOK8",
        "sp1.1700000300.rtxwqMg6WIxapu6yJJ9_wIj6OCAubCo8vC5zyshu6qY.RUCgi61ZWRJjgk5DiYZyTSy6OmdNdhkyai1TdeMWJ5s",
        "sp1.1700000300.mLDVwGBt4h-FZEmyW7LhYpRMge8yuRiBKiyNQ7iIvV0.-5E36HHoUgj0VAc2bq89xFwfdh3JT_EljYZ6I5qs7W4",
        "sp1.1700000300.MxAwgBZKcOnDLWOCTRfVPBmSnRLrpuWIN2AA-sL2hFU.UZPl0K6K43BjQGU2M0bUr9JEK9tg3gQJAxSY5LAEEOU",
        "sp1.1700000300.qaYmV_LQrsUa43Po6tXKhV7WaomIG-H_lUsWsXdh_d8.AmjbY00gBH1dkJvhNQqLbdymPw2urPL5X51YFKSzoJM",
        "sp1.1700000300.H3RNBUAD06SjMmLbBCTx3F1Ph2iw3FbTzxbLtJAuagk.QKKwGEnki55lbUQtVvqvB9zBuuj2QTIO519kvLEvcLU",
        "sp1.1700000300.2fz3Nj7uRmETl6PzqS9aoevMjSifNl3yslO4jUDXzwM.86Cj4xD7WGMBJMZl8EF3Zn2-MGKlUQZm1Dw0CZbhJK4",
        "sp1.1700000300.nyaXQoxPetjAUZZymn0tFKn7PFzapx3qGuD83QIE3cs.cxVTLUnFajcXxKiWja64ZYrVmjviPmXNs8f0C3BRDrQ",
        "sp1.1700000300.9V3qd2YBgzsByu1IQz2FNaQVs_BXViGxGcK_VvuLQkI.qELCoAtnBk84RER2FkKvedAPk1MGwLeGxFmKrTF-9IA",
        "sp1.1700000300.1dQ1wl2yaQhHevItmDbJmUlEdYiKKZxL18PDzKMmt4k.z0helxFz3i05Pwgk_6uc8YgNF5Tet8HoH0KryFviXVk",
        "sp1.1700000300.Yh5ZaWkLtxWxm6FdG-xwgoYfLD8l0Tq5pI3EVzeDrQE.H8AOaxcSPKNjyONWuwekUXMaldu4G6R87VkwZ9NXOPM",
        "sp1.1700000300.9XRBfkzbu80cs2aBLz9D-8qHxwxYTOmn1ES5zAgURPY.1yKjy1IkuxcB3bfsONlG85qZ2PWdW8WUdte6g-Sgtmw",
        "sp1.1700000300.pOMvP6iYUTv9g4XsYh2NKNVqlUoPDN1Fstu1T_Qz2AY.fvyWBszLsncLcQXS5n-c8_mNrZhUqBT5hto-RE1F8Vs",
        "sp1.1700000300.cgm6YHF10aX8M0irfyB3lEtE6PzjKkKQGYYxnOUPHnM._8vMwO3wbqif-Ttx_IJcChpD8MEuMbG_z4gHP2oOC88",
        "sp1.1700000300.Q0hBjMBgmn2W0G1eqBmShy1Arg82W09pjQ-H9XYbLUk.lhMkjnGpF_-eVbKv_PogPFLoPLoi1tck3dZePkmaws0",
        "sp1.1700000300.ZDH7GFjNCZNaXGy5cvzLNhVm-WDbgoRoEdkCYLgknOM.N3jSSyypwd3yJ9RsjrO1VXKPuNWdCl8-V_ASbCYq0TY",
        "sp1.1700000300.w4ItAloW_ASyYy3Wktd1ltAo7lCIj9tL5vCH4ToyrXA.1DryhJQPnSfcUAjOfhEf3Xl4Ed2TBQwYH61P6_0jRyI",
        "sp1.1700000300.bhCW9MANPCdIkCUiahJWZP_p1vCANRVO1xIsF89xwpc.R0a7gKGD3ISaoR_tJKKhYLMnS46qRmtr6HPM4HCbYTs",
        "sp1.1700000300.FDN2YDxhKGFC7RSt8tjr0PDq90pqE0aAl3gHVwxd65w.yyEKsYP4_eh61WzczaGqdyVOBuCOcLHhzZ4wE_Cdi-Q",
        "sp1.1700000300.0mQriSGORDQ02yLfOaLlSyKKvluyH6fgva7zIeobUW0.gUbqRi7j2Prnm4bh_NEjyC0JJSutxAh39Fz6YWme-4U",
        "sp1.1700000300.wXDNPUy1eAIaJZwj2nzF56dG7RPUBtfLV7xXuX-kLWk.0RezlhquRmirzIzwmZFXChq73C4YUUua_TqPzSanaXw",
        "sp1.1700000300.LojKIVfhfIuOimKVs6UItt6cTbF6lopesB02se-eqDg.Ze27PoF8jRPgMKA1782WdqmpNQ0jtf6BB-exO1acrPE",
        "sp1.1700000300.20mongHl2S_vHThW1aPc0xrBTvBg63EM_WThuAaMeac.wB7bcPca-kX4HrhRElJ7eftmAQ0ULqNdEY9HAdWrzL8",
        "sp1.1700000300.LpW71Vfd49V2SVGBtPGmu2JsiAGxrCWtyHxeG72hSHU.xVJc3--Hwm_ngJ1eB0_38KhRnb6wyNMfYcnReb0GS8w",
        "sp1.1700000300.oEXvW_wzMIpnkXxTpI6vbh7p54ZNWAQAe7VNhOFMJto.0GBCBIHo_q5vyANFIGR1EGM01hlcDpPsINDmasDSEgE",
        "sp1.1700000300.T_G1b2hJZD07umlwPemiLP8C87_zQABz8JxoPQWeZJU.fp33cb9-bLumcMIlOORLvDi_XmLjqFF3De0myGhaj_w",
        "sp1.1700000300.aZID0_smVGRnEtyJAD2bn3JoAACNF55D2WJDoph1Dmc.6mcUNLUthaLIL3eMms6u1gvkK2XZgIsrufKJWJpL1KA",
        "sp1.1700000300.MAGLS6z8Z2l5abNkC9F2jXNOnJw-6swrn5Gl1JCUW7Y.EJCAwnee70b4VxHXd1NeyWBQ2Ir6ZXaKcrN7wP4WsM0",
        "sp1.1700000300.Oz3Pm1r9vIGDyepj1A6WpDsbmPMOljTG1EDnh6zw-ag.kSQnTu6YmBKXFZp4e_x-XO4rRrEy0Lfkp5BFKSi-76k",
        "sp1.1700000300.T_UlvdjrFug0yRLEyvLlh9sA5PJn0MKnXVQoZ8ItZCM.IRO7I4GEP__FRufQVvA6EQjUdNtu9sHskvmOjkBaC_I",
        "sp1.1700000300.3vpMnKLbBvdCOKvfkO2tAmApVJjvOt20NuzVO6QXIWs.n4k12IszsY6WovpsB7Ncb9zYn5Mbr3-ZCetSMEBdzWk",
        "sp1.1700000300.ycRu2s-Jn0Lh-9xjT-qwTSbrvrxapJbvxr42Cjq2uAw.WbH8qZ-pdSwwEWtx_PUJRK45d6VkyxRysUfDWIsnce8",
        "sp1.1700000300.p895pJQ8v9zuBTYdjkddvHNGtqY49_yib0dtS4iXzNA.ynhrpPXKZRBTzsByrYFC-izit_6CAcmraLfiiMgIJUw"
    ]

    let fault: String
    let index: Int
    init(_ fault: String, _ index: Int = 0) { self.fault = fault; self.index = index }
    private var signedIn = false
    private(set) var requests: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func release() { gate?.resume(); gate = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "search.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && signedIn)
        let mailbox = "/api/workspace/mailbox"
        let proof = request.value(forHTTPHeaderField: "X-Search-Proof")
        if url.path != mailbox + "/search/body" { #expect(proof == nil) }
        if url.path == mailbox + "/metrics" && url.query == nil {
            let result = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: result.status, body: result.data)
        }
        if url.path == mailbox, url.query?.contains("identity=") != true {
            let result = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: result.status, body: result.data)
        }
        requests.append(url.path)
        typealias JSON = [String: Any]
        func object(_ json: String) throws -> JSON {
            try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? JSON)
        }
        // Trim unused list fields. The active page and body are frozen Web responses.
        var source = try object([
            #"{"legacy":{"folder":"inbox","section":"inbox","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","inboxCategory":"primary","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"alert\"","filter":"unread","category":"primary","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]},"page":{"version":1,"folder":"inbox","query":"subject:\"alert\"","filter":"unread","category":"primary","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"proof":"sp1.1700000300.rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU.szcdpNSVOVlVvkNLQvFHWlTtieDu2CIoQKfFnGf_Ubk"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}}"#,
            #"{"legacy":{"folder":"inbox","section":"inbox","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","inboxCategory":"primary","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]},"page":{"version":1,"folder":"inbox","query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"proof":"sp1.1700000300.rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU.CSBgalJNyY1w6jZVXcX2I6anCFQyROaWayBEJYCBoM0"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}}"#,
            #"{"legacy":{"folder":"sent","section":"sent","messages":[{"id":"sent-1","folder":"sent","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","recipientAddressId":null,"toEmail":"bob@example.test","subject":"Delivery report","body":"","sentAt":"2026-08-13T09:00:00.000Z","read":true,"starred":false,"deliveryStatus":"delivered","entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"report\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]},"page":{"version":1,"folder":"sent","query":"subject:\"report\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"limit":40,"messages":[{"id":"sent-1","entityKind":"message","folder":"sent","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Delivery report","sentAt":"2026-08-13T09:00:00.000Z","read":true,"starred":false,"deliveryStatus":"delivered","revision":"PvQBbWtlLrxGH9SmiUojBtT2Iy8NStAbupflCSpQ9nM","expiresAt":1700000300,"proof":"sp1.1700000300.PvQBbWtlLrxGH9SmiUojBtT2Iy8NStAbupflCSpQ9nM.Go_evLU40VmfDO6rX94juI1NCr9Q3u6n-8nzH24ojhs"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"sent-1","entityKind":"message","domainId":"zone","addressId":"addr","folder":"sent","ownerUserId":"user-1","status":"active","revision":"PvQBbWtlLrxGH9SmiUojBtT2Iy8NStAbupflCSpQ9nM","expiresAt":1700000300,"body":"sent body","bodyState":"text"}}"#,
            #"{"legacy":{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","toEmail":"d@example.test","subject":"Draft alert","body":"","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","entityKind":"draft","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]},"page":{"version":1,"folder":"drafts","query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"limit":40,"messages":[{"id":"draft-1","entityKind":"draft","folder":"drafts","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Draft alert","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","revision":"xWPYPl_yrr3X6kXNRIhWslMaxm14G39UZEBflK249P8","expiresAt":1700000300,"proof":"sp1.1700000300.xWPYPl_yrr3X6kXNRIhWslMaxm14G39UZEBflK249P8.sLscCu9XBsf2pLi7Npd4n4a6CJpdMNzbQUyDgcdqoe0"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"draft-1","entityKind":"draft","domainId":"zone","addressId":"addr","folder":"drafts","ownerUserId":"user-1","status":"active","revision":"xWPYPl_yrr3X6kXNRIhWslMaxm14G39UZEBflK249P8","expiresAt":1700000300,"body":"draft body","bodyState":"text"}}"#,
            #"{"legacy":{"folder":"inbox","section":"inbox","messages":[{"id":"inbox-z","folder":"inbox","source":"workspace","inboxCategory":"primary","fromName":"Zed","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","preview":"preview z","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"Alpha\"","filter":"unread","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]},"page":{"version":1,"folder":"inbox","query":"subject:\"Alpha\"","filter":"unread","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"limit":40,"messages":[{"id":"inbox-z","entityKind":"message","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Alpha incident","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"proof":"sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.ZkmqKIGUydnWD1vDpW0kskuO7EZl5H4jjE6ZgLSA7ks"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"inbox-z","entityKind":"message","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"body":"body z","bodyState":"text"}}"#
        ][index])
        let paged = fault.hasPrefix("page")
        if paged {
            source["page"] = try object(#"{"version":1,"folder":"inbox","query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"M2C_zphxesh1fvwXEH9By0hIHEjIeTET-cZJuqk6EcI","expiresAt":1700000300,"proof":"sp1.1700000300.M2C_zphxesh1fvwXEH9By0hIHEjIeTET-cZJuqk6EcI.nkHwxunNBsuSvdOErECu9ofwnf6OIoVnn5fQhF4lNH8"}],"nextCursor":null,"hasMore":false}"#)
            source["text"] = try object(#"{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"M2C_zphxesh1fvwXEH9By0hIHEjIeTET-cZJuqk6EcI","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}"#)
        }
        var legacy = try #require(source["legacy"] as? JSON)
        var active = try #require(source["page"] as? JSON)
        let original = try #require((active["messages"] as? [JSON])?.first)
        let kind = index == 1 || index == 2 ? "domain" : "address"
        let key = kind == "domain" ? "zone" : "addr"
        let identity = "identity=\(kind):\(key)"
        let folder = ["inbox","inbox","sent","drafts","inbox"][index]
        let category = index == 0 ? "&category=primary" : ""
        let filter = index == 0 || index == 4 ? "unread" : "all"
        let query = "subject:%22" + (["alert","alert","report","alert","Alpha"][index]) + "%22"
        let scope = "folder=\(folder)&query=\(query)&filter=\(filter)\(category)&\(identity)"
        var data: JSON
        switch url.path {
        case "/api/workspace/mail-identities":
            #expect(url.query == nil)
            var catalog = #"{"domains":[{"id":"zone","domain_name":"example.test","owner_user_id":"user-1","enabled":1}],"addresses":[{"id":"addr","domain_id":"zone","email":"ada@example.test","owner_user_id":"user-1","lifecycle_status":"active","deleted_at":null}]}"#
            if requests.count > 5 {
                if fault == "drift" { catalog = catalog.replacingOccurrences(of: "ada@", with: "new@") }
                if fault == "lateDirectory" { await withCheckedContinuation { gate = $0 } }
            }
            data = try object(catalog)
        case mailbox + "/metrics":
            #expect(url.query == identity)
            data = ["metricsScope":["identityFilter":["kind":kind,"id":key]],"metrics":try object(#"{"inboxCount":3,"unreadCount":2,"sentCount":1,"draftsCount":1,"archiveCount":0,"starredCount":2,"trashCount":0}"#)]
        case mailbox:
            let base = "folder=\(folder)&\(identity)&limit=20" + (filter == "unread" ? "&filter=unread" : "") + category
            if url.query == base {
                legacy["messages"] = [JSON]()
                legacy["query"] = ""
            } else {
                #expect(url.query == base + "&q=" + query)
                var row = try #require((legacy["messages"] as? [JSON])?.first)
                switch fault {
                case "mailbox": row[folder == "inbox" ? "toEmail" : "fromEmail"] = "other@example.test"
                case "envelope": row["envelopeRecipient"] = "other@example.test"
                case "unknownStar": row["starred"] = nil
                case "malformed": row["toEmail"] = ["unexpected"]
                default: break
                }
                legacy["messages"] = [row]
            }
            data = ["page":legacy]
        case mailbox + "/search":
            let second = paged && requests.filter { $0 == mailbox + "/search" }.count == 2
            #expect(url.query == scope + "&limit=40" + (second ? "&cursor=" + Self.cursor : ""))
            if paged && !second {
                var rows = Self.signatures.enumerated().map { index, signature in
                    var row = original
                    row["id"] = String(format: "email:recent-%03d", 40 - index)
                    row["sentAt"] = "2026-08-14T13:00:00.000Z"
                    row["proof"] = signature
                    row["revision"] = String(signature.split(separator: ".")[2])
                    return row
                }
                if fault == "pageForeign" { rows[38]["addressId"] = "other" }
                active["messages"] = rows
                active["hasMore"] = true
                active["nextCursor"] = fault == "pageWiden" ? Self.widenedCursor : Self.cursor
                data = ["page":active]
                break
            }
            if fault == "pageDrift" { active["identityFilter"] = NSNull() }
            if fault == "unsupported" { return .init(status: 503, body: Data()) }
            if fault == "latePage" { await withCheckedContinuation { gate = $0 } }
            var row = original
            switch fault {
            case "owner": row["ownerUserId"] = "other"
            case "domain": row["domainId"] = "other"
            case "address": row["addressId"] = "other"
            case "expired": row["expiresAt"] = 1_700_000_000
            case "kind": row["entityKind"] = "draft"
            case "widen": active["identityFilter"] = NSNull()
            case "swap": active["identityFilter"] = ["kind":"domain","id":"addr"]
            case "category": active["category"] = "all"
            case "unread": active["filter"] = "all"
            case "query": active["query"] = "alert"
            default: break
            }
            active["messages"] = [row]
            data = ["page":active]
        case mailbox + "/search/body":
            let id = try #require(original["id"] as? String)
            let entity = try #require(original["entityKind"] as? String)
            #expect(url.query == scope + "&id=\(id)&entityKind=\(entity)&domainId=zone&addressId=addr")
            #expect(proof == original["proof"] as? String)
            if fault == "stale" { return .init(status: 409, body: Data()) }
            if ["lateBody","401","cancel"].contains(fault) { await withCheckedContinuation { gate = $0 } }
            if fault == "401" { return .init(status: 401, body: Data()) }
            data = try #require(source["text"] as? JSON)
            if fault == "bodyDomain" { data["domainId"] = "other" }
            if fault == "revision" { data["revision"] = String(repeating: "B", count: 43) }
        default: Issue.record("Unexpected route"); throw PREPasswordSession.Failure.denied
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":data]))
    }
}

@MainActor private func identityProofModel(_ service: IdentityProofFixture) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    model.setMailboxEditsEnabled(true)
    await model.showCountIdentities()
    let index = service.index
    let domain = index == 1 || index == 2
    let option = try #require(model.identityCounts.options.first { $0.kind == (domain ? .domain : .address) })
    await model.showCounts(for: option)
    let scope: IdentityMail.Scope = [.unread,.inbox,.sent,.drafts,.unread][index]
    await model.showIdentityMail(scope, category: index == 0 ? .primary : .all)
    let page = try #require(model.identityCounts.mail)
    var criteria = MailboxSearchForm()
    criteria.subject = ["alert","alert","report","alert","Alpha"][index]
    await model.reviseIdentityMail(page, .search(criteria))
    #expect(await service.requests.count == 5)
    return model
}

@Test @MainActor func identityProofRetainsDirectoryFolderAndUnread() async throws {
    for index in 0..<5 {
        let service = IdentityProofFixture("", index)
        let model = try await identityProofModel(service)
        let page = try #require(model.identityCounts.mail)
        let row = try #require(page.rows.first)
        #expect(!row.canReadText && page.canVerify(row))
        await model.openIdentityText(row)
        #expect(model.identityCounts.mail?.reading == nil)
        #expect(await service.requests.count == 5)
        await model.verifyIdentityText(row)
        #expect(model.identityCounts.mail?.reading?.text == ["incoming body","incoming body","sent body","draft body","body z"][index])
        #expect(model.identityCounts.mail?.rows.first?.read == (index == 2 || index == 3))
        #expect(model.inboxUnreadCount == 8 && model.identityCounts.totals?.unreadCount == 2)
        #expect(model.selectedServerDraft == nil && model.localDraftStage == nil)
        model.closeIdentityText()
        #expect(model.identityCounts.mail?.query == page.query && model.identityCounts.mail?.reading == nil)
        #expect(await service.requests.count == 8)
        await model.reviseIdentityMail(page, .reload)
        await model.verifyIdentityText(row)
        #expect(await service.requests.count == 10)
        #expect(model.identityCounts.mail?.reading == nil)
    }
}

@Test @MainActor func identityProofRejectsChangedOrUnsupportedResults() async throws {
    let summary = ["envelope","mailbox","unknownStar","malformed"]
    let pages = ["owner","domain","address","expired","kind","widen","swap","category","unread","query","unsupported"]
    for fault in summary + ["drift"] + pages + ["stale","bodyDomain","revision"] {
        let service = IdentityProofFixture(fault)
        let model = try await identityProofModel(service)
        let row = try #require(model.identityCounts.mail?.rows.first)
        await model.verifyIdentityText(row)
        #expect(model.identityCounts.mail?.reading?.text == nil, "\(fault)")
        #expect((model.identityCounts.mail?.reading?.failed == true) == !summary.contains(fault))
        model.closeIdentityText()
        await model.verifyIdentityText(row)
        let expected = summary.contains(fault) ? 5 : fault == "drift" ? 6 : pages.contains(fault) ? 7 : 8
        #expect(await service.requests.count == expected, "\(fault)")
        #expect(model.identityCounts.mail?.reading == nil)
    }
}

@Test @MainActor func identityProofDropsLateOrCancelledReadsAndRetires401() async throws {
    for fault in ["lateDirectory","latePage","lateBody","401","cancel"] {
        let service = IdentityProofFixture(fault)
        let model = try await identityProofModel(service)
        let row = try #require(model.identityCounts.mail?.rows.first)
        let task = Task { await model.verifyIdentityText(row) }
        for _ in 0..<4000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault == "cancel" { task.cancel() }
        model.closeIdentityText()
        model.backToCountIdentities()
        await service.release()
        await task.value
        #expect(model.identityCounts.mail == nil && model.identityCounts.selected == nil)
        #expect((model.status == .ready) == (fault != "401"))
        #expect(await service.requests.count == (fault == "lateDirectory" ? 6 : fault == "latePage" ? 7 : 8))
    }
}
@Test @MainActor func identityProofChecksEveryDomainPageAndCursor() async throws {
    for mode in ["pageOK","pageForeign","pageWiden","pageDrift"] {
        let service = IdentityProofFixture(mode, 1)
        let model = try await identityProofModel(service)
        let row = try #require(model.identityCounts.mail?.rows.first)
        await model.verifyIdentityText(row)
        #expect(model.identityCounts.mail?.reading?.text == (mode == "pageOK" ? "incoming body" : nil))
        #expect(await service.requests.count == (mode == "pageOK" ? 9 : mode == "pageDrift" ? 8 : 7))
    }
}
@Test @MainActor func identityProofRejectsWrongWorkspaceRecipient() async throws {
    for fault in ["mailbox","envelope","drift","domain","bodyDomain"] {
        let service = IdentityProofFixture(fault, 4)
        let model = try await identityProofModel(service)
        let row = try #require(model.identityCounts.mail?.rows.first)
        await model.verifyIdentityText(row)
        #expect(model.identityCounts.mail?.reading?.text == nil)
        let count = ["mailbox":5,"envelope":5,"drift":6,"domain":7,"bodyDomain":8][fault]
        #expect(await service.requests.count == count)
    }
}
#endif
