#if os(macOS)
import CryptoKit
import XCTest
@testable import GamePadHost

private func hexData(_ hex: String) -> Data {
    let chars = Array(hex)
    var out = Data(capacity: chars.count / 2)
    for i in stride(from: 0, to: chars.count, by: 2) {
        let byte = UInt8(String(chars[i..<(i + 2)]), radix: 16)!
        out.append(byte)
    }
    return out
}

final class CryptoEngineTests: XCTestCase {
    func testRfc9382AppendixBVectorP256() throws {
        let w = hexData("2ee57912099d31560b3a44b1184b9b4866e904c49d12ac5042c97dca461b1a5f")
        let x = hexData("43dd0fd7215bdcb482879fca3220c6a968e66d70b1356cac18bb26c84a78d729")
        let y = hexData("dcb60106f276b02606d8ef0a328c02e4b629f84f89786af5befb0bc75b6e66be")
        let expectedPA = hexData("04a56fa807caaa53a4d28dbb9853b9815c61a411118a6fe516a8798434751470f9010153ac33d0d5f2047ffdb1a3e42c9b4e6be662766e1eeb4116988ede5f912c")
        let expectedPB = hexData("0406557e482bd03097ad0cbaa5df82115460d951e3451962f1eaf4367a420676d09857ccbc522686c83d1852abfa8ed6e4a1155cf8f1543ceca528afb591a1e0b7")
        let expectedKe = hexData("0e0672dc86f8e45565d338b0540abe69")
        let expectedCA = hexData("58ad4aa88e0b60d5061eb6b5dd93e80d9c4f00d127c65b3b35b1b5281fee38f0")
        let expectedCB = hexData("d3e2e547f1ae04f2dbdbf0fc4b79f8ecff2dff314b5d32fe9fcef2fb26dc459b")

        let (gotX, pA) = try CryptoEngine.spake2ClientStart(w: w, xOverride: x)
        XCTAssertEqual(gotX, x)
        XCTAssertEqual(pA, expectedPA)

        let idA = Data("server".utf8)
        let idB = Data("client".utf8)
        let hostOut = try CryptoEngine.spake2HostRespond(
            w: w,
            pA: pA,
            yOverride: y,
            identityA: idA,
            identityB: idB,
            aad: Data()
        )
        XCTAssertEqual(hostOut.pB, expectedPB)
        XCTAssertEqual(hostOut.ke, expectedKe)
        XCTAssertEqual(hostOut.expectedClientMac, expectedCA)
        XCTAssertEqual(hostOut.hostMac, expectedCB)

        let cliOut = try CryptoEngine.spake2ClientCompute(
            w: w,
            x: x,
            pA: pA,
            pB: hostOut.pB,
            identityA: idA,
            identityB: idB,
            aad: Data()
        )
        XCTAssertEqual(cliOut.ke, expectedKe)
        XCTAssertEqual(cliOut.cA, expectedCA)
        XCTAssertEqual(cliOut.expectedCB, expectedCB)
    }

    func testSpake2WrongPinFailsConfirmation() throws {
        let hostW = CryptoEngine.deriveSpake2W(secret: Data("482913".utf8), authMode: 0x00)
        let badW = CryptoEngine.deriveSpake2W(secret: Data("000000".utf8), authMode: 0x00)
        let (x, pA) = try CryptoEngine.spake2ClientStart(w: badW)
        let hostOut = try CryptoEngine.spake2HostRespond(w: hostW, pA: pA)
        let cliOut = try CryptoEngine.spake2ClientCompute(w: badW, x: x, pA: pA, pB: hostOut.pB)
        XCTAssertFalse(CryptoEngine.constantTimeEqual(cliOut.cA, hostOut.expectedClientMac))
    }

    func testKeyNoncePairsNeverRepeatAcrossReconnects() throws {
        let root = SymmetricKey(data: Data(repeating: 0x42, count: 32))
        var seen = Set<Data>()
        for conn in UInt8(0)..<5 {
            let cNonce = Data(repeating: conn, count: 16)
            let hNonce = Data(repeating: conn &+ 10, count: 16)
            let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(rootPsk: root, clientNonce: cNonce, hostNonce: hNonce)
            let kC2HBytes = kC2H.withUnsafeBytes { Data($0) }
            let kH2CBytes = kH2C.withUnsafeBytes { Data($0) }
            XCTAssertNotEqual(kC2HBytes, kH2CBytes)
            for seq in UInt64(1)...50 {
                let n1 = Data(try CryptoEngine.buildNonce(direction: .phoneToMac, sequence: seq))
                let n2 = Data(try CryptoEngine.buildNonce(direction: .macToPhone, sequence: seq))
                XCTAssertTrue(seen.insert(kC2HBytes + n1).inserted)
                XCTAssertTrue(seen.insert(kH2CBytes + n2).inserted)
            }
        }
    }

    func testEd25519VerifyRejectsTamperedPayloadAndBadSig() {
        XCTAssertFalse(CryptoEngine.verifyReleaseEd25519(payload: Data("hello".utf8), signature: Data(repeating: 0, count: 64)))
        XCTAssertFalse(CryptoEngine.verifyReleaseEd25519(payload: Data("hello".utf8), signature: Data(repeating: 0, count: 12)))
    }
}
#endif
