import AppKit
import CoreBluetooth
import Foundation

// MARK: - 字节与编码工具

enum HexUtil {
    static func toHex(_ data: Data, spaced: Bool = false) -> String {
        let sep = spaced ? " " : ""
        return data.map { String(format: "%02X", $0) }.joined(separator: sep)
    }

    static func fromHex(_ hex: String) -> Data? {
        let clean = hex.filter { !$0.isWhitespace && $0 != "-" && $0 != ":" }
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    static func decodeGB18030(_ data: Data) -> String {
        let trimmed = data.prefix(while: { $0 != 0x00 })
        if trimmed.isEmpty { return "" }
        let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
        if let str = String(data: trimmed, encoding: String.Encoding(rawValue: nsEnc)) {
            return str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let utf8 = String(data: trimmed, encoding: .utf8) {
            return utf8.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return toHex(Data(trimmed))
    }

    static func maskMiddle(_ text: String, keepPrefix: Int = 4, keepSuffix: Int = 4) -> String {
        if text.count <= keepPrefix + keepSuffix {
            return String(repeating: "*", count: max(1, text.count))
        }
        let pre = text.prefix(keepPrefix)
        let suf = text.suffix(keepSuffix)
        return "\(pre)****\(suf)"
    }

    static func maskPlate(_ plate: String) -> String {
        let chars = Array(plate)
        guard chars.count >= 4 else { return plate }
        let first = String(chars[0])
        let last2 = String(chars.suffix(2))
        let stars = String(repeating: "*", count: max(2, chars.count - 3))
        return "\(first)\(stars)\(last2)"
    }

    static func formatBCDDate(_ data: Data) -> String {
        let hex = toHex(data)
        guard hex.count == 8 else { return hex }
        let y = hex.prefix(4)
        let m = hex.dropFirst(4).prefix(2)
        let d = hex.dropFirst(6).prefix(2)
        return "\(y)-\(m)-\(d)"
    }
}

// MARK: - 协议引擎（离线可测，纯只读指令）

enum ObuProtocolMode: String {
    case genvict = "genvict"
    case xinguobiao = "xinguobiao"

    var displayName: String {
        switch self {
        case .genvict: return "金溢 33 帧"
        case .xinguobiao: return "新国标 50 帧"
        }
    }
}

struct ProtobufLite {
    /// 从 Varint 编码读取无符号整数，返回 (value, nextIndex)
    static func readVarint(_ data: Data, from start: Int) -> (UInt64, Int)? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var i = start
        while i < data.count && shift <= 63 {
            let b = data[i]
            result |= UInt64(b & 0x7F) << shift
            i += 1
            if (b & 0x80) == 0 {
                return (result, i)
            }
            shift += 7
        }
        return nil
    }

    static func encodeVarint(_ value: UInt64) -> Data {
        var v = value
        var out = Data()
        repeat {
            var b = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
        } while v != 0
        return out
    }

    /// 提取 protobuf 中指定 fieldNumber 的 length-delimited 字段 (wireType 2)
    static func extractBytesField(_ data: Data, fieldNumber: UInt64) -> Data? {
        var i = 0
        while i < data.count {
            guard let (tag, afterTag) = readVarint(data, from: i) else { return nil }
            let wireType = tag & 0x07
            let num = tag >> 3
            i = afterTag
            switch wireType {
            case 0: // varint
                guard let (_, next) = readVarint(data, from: i) else { return nil }
                i = next
            case 2: // length-delimited
                guard let (len, start) = readVarint(data, from: i) else { return nil }
                let end = start + Int(len)
                guard end <= data.count else { return nil }
                if num == fieldNumber {
                    return data.subdata(in: start..<end)
                }
                i = end
            case 5: // 32-bit
                guard i + 4 <= data.count else { return nil }
                i += 4
            case 1: // 64-bit
                guard i + 8 <= data.count else { return nil }
                i += 8
            default:
                return nil
            }
        }
        return nil
    }
}

enum AirSyncEvent: Equatable {
    case authReq
    case initReq
    case dataPush(Data)
    case other(cmdId: UInt16, payload: Data)
}

final class AirSyncCodec {
    // 来自 GenvictDataUtil.js：makeAuthResponse / makeInitResponse
    static let authResponse = HexUtil.fromHex("FE0100124E2100010A06080012024F4B1200")!
    static let initResponse = HexUtil.fromHex("FE0100164E2300020A06080012024F4B100018002000")!

    private var buffer = Data()
    private var expectedLen: Int = 0
    private(set) var seq: UInt16 = 3

    func reset() {
        buffer.removeAll()
        expectedLen = 0
    }

    func resetSequence() {
        seq = 3
    }

    static func split20(_ data: Data) -> [Data] {
        var chunks: [Data] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + 20, data.count)
            chunks.append(data.subdata(in: offset..<end))
            offset = end
        }
        return chunks
    }

    func wrapSendData(_ innerFrame: Data) -> [Data] {
        var proto = Data([0x0A, 0x00, 0x12])
        proto.append(ProtobufLite.encodeVarint(UInt64(innerFrame.count)))
        proto.append(innerFrame)
        proto.append(contentsOf: [0x18, 0x00])

        let totalLen = UInt16(proto.count + 8)
        let currentSeq = seq
        seq += 1
        if seq > 15 { seq = 1 }

        var packet = Data([
            0xFE, 0x01,
            UInt8((totalLen >> 8) & 0xFF), UInt8(totalLen & 0xFF),
            0x75, 0x31,
            UInt8((currentSeq >> 8) & 0xFF), UInt8(currentSeq & 0xFF)
        ])
        packet.append(proto)
        return Self.split20(packet)
    }

    func feed(_ chunk: Data) -> [AirSyncEvent] {
        var events: [AirSyncEvent] = []
        buffer.append(chunk)

        while true {
            // 对齐 FE 01 帧头
            if buffer.count >= 2 && !(buffer[0] == 0xFE && buffer[1] == 0x01) {
                if let idx = buffer.firstIndex(of: 0xFE) {
                    buffer.removeSubrange(0..<idx)
                } else {
                    buffer.removeAll()
                    expectedLen = 0
                    break
                }
            }
            guard buffer.count >= 4 else { break }
            if expectedLen == 0 {
                let len = (Int(buffer[2]) << 8) | Int(buffer[3])
                if len < 8 || len > 4096 {
                    // 无效长度头，丢弃首字节重新同步
                    buffer.removeFirst()
                    continue
                }
                expectedLen = len
            }
            guard buffer.count >= expectedLen else { break }
            let packet = buffer.subdata(in: 0..<expectedLen)
            buffer.removeSubrange(0..<expectedLen)
            expectedLen = 0

            let cmdId = (UInt16(packet[4]) << 8) | UInt16(packet[5])
            let body = packet.count > 8 ? packet.subdata(in: 8..<packet.count) : Data()

            switch cmdId {
            case 0x2711:
                events.append(.authReq)
            case 0x2713:
                events.append(.initReq)
            case 0x2712:
                if let inner = ProtobufLite.extractBytesField(body, fieldNumber: 2) {
                    events.append(.dataPush(inner))
                } else {
                    events.append(.other(cmdId: cmdId, payload: body))
                }
            default:
                events.append(.other(cmdId: cmdId, payload: body))
            }
        }
        return events
    }
}

final class ObuFrameCodec {
    private(set) var frameSeq: UInt8 = 1
    private var reasmChunks: [Data] = []
    private var expectedCount: Int = 0

    func resetReassembly() {
        reasmChunks.removeAll()
        expectedCount = 0
    }

    func resetSequence() {
        frameSeq = 1
    }

    /// 组金溢 33 帧（BCC 不含首字节 0x33）
    func encodeGenvict(_ payload: Data) -> [Data] {
        frameSeq += 1
        if frameSeq > 15 { frameSeq = 1 }
        let seq = frameSeq

        let pieces = Self.chunk(payload, size: 95)
        var frames: [Data] = []
        for (idx, piece) in pieces.enumerated() {
            let ctrl: UInt8 = (idx == 0)
                ? UInt8(0x80 + pieces.count - 1)
                : UInt8(pieces.count - idx - 1)
            var frame = Data([0x33, seq, ctrl, UInt8(piece.count)])
            frame.append(piece)
            var bcc: UInt8 = 0
            for i in 1..<frame.count {
                bcc ^= frame[i]
            }
            frame.append(bcc)
            frames.append(frame)
        }
        return frames
    }

    /// 组新国标 50 帧（BCC 包含首字节 0x50）
    func encodeXinguobiao(_ payload: Data) -> [Data] {
        let pieces = Self.chunk(payload, size: 95)
        var frames: [Data] = []
        for (idx, piece) in pieces.enumerated() {
            let ctrl: UInt16 = (idx == 0)
                ? UInt16(0x8000 + pieces.count)
                : UInt16(idx + 1)
            var frame = Data([
                0x50,
                UInt8((ctrl >> 8) & 0xFF),
                UInt8(ctrl & 0xFF),
                UInt8(piece.count)
            ])
            frame.append(piece)
            var bcc: UInt8 = 0
            for i in 0..<frame.count {
                bcc ^= frame[i]
            }
            frame.append(bcc)
            frames.append(frame)
        }
        return frames
    }

    func encode(_ payload: Data, mode: ObuProtocolMode) -> [Data] {
        switch mode {
        case .genvict: return encodeGenvict(payload)
        case .xinguobiao: return encodeXinguobiao(payload)
        }
    }

    /// 解包收到的内层帧；返回完整重组 payload（若已凑齐且非 0x96 状态帧）
    func feed(_ innerFrame: Data, mode: ObuProtocolMode) -> (payload: Data?, ignoredStatus: Bool) {
        guard innerFrame.count >= 5 else { return (nil, false) }
        if reasmChunks.isEmpty {
            switch mode {
            case .genvict:
                let ctrl = innerFrame[2]
                guard ctrl >= 0x80 else { return (nil, false) }
                expectedCount = Int(ctrl - 0x80 + 1)
            case .xinguobiao:
                let ctrl = (Int(innerFrame[1]) << 8) | Int(innerFrame[2])
                guard ctrl >= 0x8000 else { return (nil, false) }
                expectedCount = ctrl - 0x8000
            }
        }
        let bodyLen = Int(innerFrame[3])
        guard innerFrame.count >= 4 + bodyLen + 1 else {
            resetReassembly()
            return (nil, false)
        }
        let chunk = innerFrame.subdata(in: 4..<(4 + bodyLen))
        reasmChunks.append(chunk)
        guard reasmChunks.count >= expectedCount else { return (nil, false) }

        var combined = Data()
        for c in reasmChunks { combined.append(c) }
        resetReassembly()
        if combined.first == 0x96 {
            return (nil, true)
        }
        return (combined, false)
    }

    static func chunk(_ data: Data, size: Int) -> [Data] {
        if data.isEmpty { return [Data()] }
        var out: [Data] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            out.append(data.subdata(in: offset..<end))
            offset = end
        }
        return out
    }
}

enum ApduCodec {
    /// 对应 GenvictDataUtil.js: s(e) + 前缀 0x80
    static func encodeApduTlv(_ apdus: [Data]) -> Data {
        var inner = Data()
        for (idx, apdu) in apdus.enumerated() {
            inner.append(UInt8(idx + 1))
            inner.append(UInt8(apdu.count))
            inner.append(apdu)
        }
        let len = inner.count
        var tlv = Data([0x80])
        if len >= 256 {
            tlv.append(0x82)
            tlv.append(UInt8(len & 0xFF))
            tlv.append(UInt8((len >> 8) & 0xFF))
        } else if len > 128 {
            tlv.append(0x81)
            tlv.append(UInt8(len & 0xFF))
        } else {
            tlv.append(UInt8(len & 0xFF))
        }
        tlv.append(inner)
        return tlv
    }

    /// 对应 GenvictBleUtil.js: E(e)
    static func decodeApduTlv(_ data: Data) -> [Data] {
        guard data.count >= 2 else { return [] }
        let lenTag = data[1]
        var totalLen = 0
        var offset = 0
        if lenTag <= 0x80 {
            totalLen = Int(lenTag)
            offset = 2
        } else if lenTag == 0x81 {
            guard data.count >= 3 else { return [] }
            totalLen = Int(data[2])
            offset = 3
        } else if lenTag == 0x82 {
            guard data.count >= 4 else { return [] }
            let bigEndian = (Int(data[2]) << 8) | Int(data[3])
            let littleEndian = Int(data[2]) | (Int(data[3]) << 8)
            let remain = data.count - 4
            totalLen = (littleEndian <= remain && littleEndian > 0) ? littleEndian : bigEndian
            offset = 4
        } else {
            return []
        }

        var results: [Data] = []
        var consumed = 0
        while consumed + 2 <= totalLen && offset + 2 <= data.count {
            let itemLen = Int(data[offset + 1])
            let start = offset + 2
            let end = start + itemLen
            guard end <= data.count else { break }
            results.append(data.subdata(in: start..<end))
            offset = end
            consumed += 2 + itemLen
        }
        return results
    }

    static func buildInitPayload(mode: ObuProtocolMode) -> Data {
        switch mode {
        case .genvict: return Data([0xA2])
        case .xinguobiao: return Data([0x80])
        }
    }

    static func buildCosPayload(mode: ObuProtocolMode, channel: UInt8, apdus: [Data]) -> Data {
        let tlv = encodeApduTlv(apdus)
        let cmd: UInt8 = (mode == .genvict) ? 0xA1 : 0x82
        let len = tlv.count
        var out = Data([
            cmd,
            channel,
            UInt8(len & 0xFF),
            UInt8((len >> 8) & 0xFF)
        ])
        out.append(tlv)
        return out
    }
}

struct ParsedObuSystemInfo {
    let issuerName: String
    let issuerHex: String
    let contractType: UInt8
    let contractVersion: UInt8
    let contractSerial: String
    let signedDate: String
    let expiredDate: String
    let tamperByte: UInt8
    let tamperDesc: String

    func formattedLines() -> [String] {
        [
            "  发行方: \(issuerName) (\(issuerHex))",
            "  协约类型: \(String(format: "0x%02X", contractType))  合同版本: \(String(format: "0x%02X", contractVersion))",
            "  合同序列号: \(contractSerial)",
            "  有效期: \(signedDate) 至 \(expiredDate)",
            "  拆机状态字节: \(String(format: "0x%02X", tamperByte)) (\(tamperDesc))"
        ]
    }
}

struct ParsedCard0015 {
    let issuerName: String
    let cardTypeDesc: String
    let cardVersion: UInt8
    let cardNumber: String
    let beginDate: String
    let endDate: String
    let plate: String
    let userType: UInt8
    let plateColor: UInt8
    let vehicleModel: UInt8

    func formattedLines() -> [String] {
        [
            "  发卡方: \(issuerName)",
            "  卡类型: \(cardTypeDesc)  卡版本: \(String(format: "0x%02X", cardVersion))",
            "  卡号: \(cardNumber)",
            "  有效期: \(beginDate) 至 \(endDate)",
            "  车牌号: \(plate)  颜色码: \(plateColor)  用户类型: \(userType)  车型码: \(vehicleModel)"
        ]
    }
}

enum EtcParser {
    static func parseObuSystemInfo(_ data: Data, masked: Bool) -> ParsedObuSystemInfo? {
        guard data.count >= 27 else { return nil }
        let issuerName = HexUtil.decodeGB18030(data.subdata(in: 0..<4))
        let issuerHex = HexUtil.toHex(data.subdata(in: 4..<8))
        let contractType = data[8]
        let contractVersion = data[9]
        let rawSerial = HexUtil.toHex(data.subdata(in: 10..<18))
        let serial = masked ? HexUtil.maskMiddle(rawSerial, keepPrefix: 4, keepSuffix: 4) : rawSerial
        let signed = HexUtil.formatBCDDate(data.subdata(in: 18..<22))
        let expired = HexUtil.formatBCDDate(data.subdata(in: 22..<26))
        let tamper = data[26]
        let tamperDesc: String
        switch tamper {
        case 0x00: tamperDesc = "正常未拆"
        case 0x01: tamperDesc = "已触发拆机/未正常安装"
        default: tamperDesc = "厂商自定义状态"
        }
        return ParsedObuSystemInfo(
            issuerName: issuerName,
            issuerHex: issuerHex,
            contractType: contractType,
            contractVersion: contractVersion,
            contractSerial: serial,
            signedDate: signed,
            expiredDate: expired,
            tamperByte: tamper,
            tamperDesc: tamperDesc
        )
    }

    static func parseCard0015(_ data: Data, masked: Bool) -> ParsedCard0015? {
        guard data.count >= 43 else { return nil }
        let issuerProv = HexUtil.decodeGB18030(data.subdata(in: 0..<4))
        let issuerCode = HexUtil.toHex(data.subdata(in: 4..<8))
        let cardType = data[8]
        let cardTypeDesc: String
        switch cardType {
        case 22: cardTypeDesc = "储值卡 (22)"
        case 23: cardTypeDesc = "记账卡 (23)"
        default: cardTypeDesc = "其他 (\(cardType))"
        }
        let cardVer = data[9]
        let rawCardNum = HexUtil.toHex(data.subdata(in: 10..<20))
        let cardNum = masked ? HexUtil.maskMiddle(rawCardNum, keepPrefix: 4, keepSuffix: 4) : rawCardNum
        let beginDate = HexUtil.formatBCDDate(data.subdata(in: 20..<24))
        let endDate = HexUtil.formatBCDDate(data.subdata(in: 24..<28))
        let rawPlate = HexUtil.decodeGB18030(data.subdata(in: 28..<40))
        let plate = masked ? HexUtil.maskPlate(rawPlate) : rawPlate
        let userType = data[40]
        let plateColor: UInt8
        let vehicleModel: UInt8
        if cardVer == 0x40 && data.count >= 45 {
            plateColor = data[43]
            vehicleModel = data[44]
        } else {
            plateColor = (data.count >= 45) ? data[44] : data[41]
            vehicleModel = data[42]
        }
        return ParsedCard0015(
            issuerName: "\(issuerProv) (\(issuerCode))",
            cardTypeDesc: cardTypeDesc,
            cardVersion: cardVer,
            cardNumber: cardNum,
            beginDate: beginDate,
            endDate: endDate,
            plate: plate,
            userType: userType,
            plateColor: plateColor,
            vehicleModel: vehicleModel
        )
    }

    static func parseBalance(_ data: Data) -> String? {
        guard data.count >= 4 else { return nil }
        let fen = (UInt32(data[0]) << 24) | (UInt32(data[1]) << 16) | (UInt32(data[2]) << 8) | UInt32(data[3])
        return String(format: "%.2f 元 (0x%08X)", Double(fen) / 100.0, fen)
    }

    static func stripSW(_ resp: Data) -> (body: Data, sw: String) {
        guard resp.count >= 2 else { return (resp, "") }
        let sw = HexUtil.toHex(resp.subdata(in: (resp.count - 2)..<resp.count))
        return (resp.subdata(in: 0..<(resp.count - 2)), sw)
    }
}

// MARK: - 广播识别与分类

let etcServiceUUIDs: Set<String> = ["FEE7", "FEE9", "FF17"]
let standardInfoServiceUUIDs: Set<String> = ["1800", "180A", "180F"]

struct AdvertisedDevice {
    let id: UUID
    var peripheral: CBPeripheral?
    var name: String
    var rssi: Int
    var connectable: Bool
    var services: Set<String>
    var manufacturerHex: String
    var isApple: Bool
    var isBaseline: Bool
    var etcTag: String?
    var packetCount: Int
    var lastSeen: Date

    var shortId: String { String(id.uuidString.suffix(8)) }
    var displayName: String { name.isEmpty ? "(无名称)" : name }
    var isEtcClue: Bool { etcTag != nil || !services.isDisjoint(with: etcServiceUUIDs) }
    var isNewWakeup: Bool { !isBaseline }
    var isNearNonApple: Bool { !isApple && rssi >= -62 }

    var label: String {
        if isEtcClue && isNewWakeup { return "ETC线索·新增" }
        if isEtcClue { return etcTag ?? "ETC线索" }
        if isNewWakeup { return "唤醒新增" }
        if isNearNonApple { return "近距" }
        return "基线"
    }

    var sortRank: Int {
        if isEtcClue && isNewWakeup { return 0 }
        if isEtcClue { return 1 }
        if isNewWakeup && !isApple { return 2 }
        if isNewWakeup { return 3 }
        if isNearNonApple { return 4 }
        return 5
    }
}

enum AdvClassifier {
    static func matchEtcName(_ name: String) -> String? {
        let u = name.uppercased()
        guard !u.isEmpty else { return nil }
        let genvictPrefixes = ["GV__GD_FK", "GV_HCB_Q1", "GV__BT_WX", "GENVICT", "GXETC_GV", "GV_BT_WX", "JY", "SD_BT_WX", "GS"]
        if genvictPrefixes.contains(where: { u.hasPrefix($0) }) { return "金溢类" }
        if u.contains("WANJI") || u.contains("WJ") { return "万集类" }
        if u.contains("CG") { return "成谷类" }
        if u.contains("JL") { return "聚利类" }
        if u.contains("ATS") { return "ATS类" }
        if ["ETC", "OBU", "ET-C", "金溢", "万集", "成谷", "聚利", "ETAG", "E-TAG"].contains(where: { u.contains($0) }) {
            return "ETC类"
        }
        return nil
    }

    static func extractServices(_ ad: [String: Any]) -> Set<String> {
        var out = Set<String>()
        for key in [CBAdvertisementDataServiceUUIDsKey, CBAdvertisementDataOverflowServiceUUIDsKey] {
            for u in ad[key] as? [CBUUID] ?? [] { out.insert(u.uuidString.uppercased()) }
        }
        if let d = ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            for k in d.keys { out.insert(k.uuidString.uppercased()) }
        }
        return out
    }
}

// MARK: - 探测步骤定义

struct ReadStep {
    let title: String
    let isInit: Bool
    let channelGenvict: UInt8
    let channelXgb: UInt8
    let apdus: [Data]
}

// MARK: - 主应用控制器（前台窗口）

final class InspectorApp: NSObject, NSApplicationDelegate, CBCentralManagerDelegate, CBPeripheralDelegate,
    NSTableViewDataSource, NSTableViewDelegate {

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 880, height: 650),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )

    let scanButton = NSButton(title: "开始扫描对照 (10s基线 + 50s唤醒)", target: nil, action: nil)
    let connectButton = NSButton(title: "连接选中设备并读取内部信息", target: nil, action: nil)
    let showAllCheck = NSButton(checkboxWithTitle: "显示全部设备", target: nil, action: nil)
    let maskCheck = NSButton(checkboxWithTitle: "日志脱敏", target: nil, action: nil)
    let statusLabel = NSTextField(labelWithString: "就绪。请点击“开始扫描对照”，在系统提示蓝牙权限时点击允许。")
    let tableView = NSTableView()
    let logView = NSTextView()
    let copyButton = NSButton(title: "复制日志", target: nil, action: nil)
    let clearButton = NSButton(title: "清空日志", target: nil, action: nil)
    let saveButton = NSButton(title: "保存报告到目录", target: nil, action: nil)

    var manager: CBCentralManager?
    var devices: [UUID: AdvertisedDevice] = [:]
    var visibleDevices: [AdvertisedDevice] = []
    var scanTimer: Timer?
    var scanStartTime: TimeInterval = 0
    var isScanning = false
    var isBaselinePhase = true
    var waitingForBluetoothToScan = false

    // 连接与协议状态机
    var activePeripheral: CBPeripheral?
    var pendingServiceDiscovery = 0
    var pendingStandardReads = 0
    var discoveredChars: [String: CBCharacteristic] = [:] // key: "SERVICE/CHAR"
    var standardValues: [String: String] = [:]
    var foundServices: Set<String> = []
    var hasReadStandard = false

    var airSync = AirSyncCodec()
    var obuFrame = ObuFrameCodec()
    var currentMode: ObuProtocolMode = .genvict
    var airSyncHandshakeDone = false
    var airSyncTimer: DispatchWorkItem?
    var connectTimeout: DispatchWorkItem?
    var stepTimeout: DispatchWorkItem?
    var txQueue: [Data] = []
    var isSending = false
    var fec7Char: CBCharacteristic?
    var fec8Char: CBCharacteristic?
    var readSteps: [ReadStep] = []
    var currentStepIndex = -1
    var triedInitXgbFallback = false
    var sessionActive = false

    let standardCharNames: [String: String] = [
        "2A00": "设备名",
        "2A19": "电量",
        "2A23": "系统ID",
        "2A24": "型号",
        "2A25": "序列号",
        "2A26": "固件版本",
        "2A27": "硬件版本",
        "2A28": "软件版本",
        "2A29": "制造商"
    ]

    var masked: Bool { maskCheck.state == .on }

    // MARK: UI 构建

    func buildUI() {
        window.title = "ETC 连通与信息读取"
        window.minSize = NSSize(width: 780, height: 540)
        window.isReleasedWhenClosed = false
        window.center()

        guard let content = window.contentView else { return }

        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(topBar)

        scanButton.bezelStyle = .rounded
        scanButton.target = self
        scanButton.action = #selector(toggleScan)
        scanButton.translatesAutoresizingMaskIntoConstraints = false

        connectButton.bezelStyle = .rounded
        connectButton.target = self
        connectButton.action = #selector(connectSelected)
        connectButton.isEnabled = false
        connectButton.translatesAutoresizingMaskIntoConstraints = false

        showAllCheck.state = .off
        showAllCheck.target = self
        showAllCheck.action = #selector(refreshTable)
        showAllCheck.translatesAutoresizingMaskIntoConstraints = false

        maskCheck.state = .on
        maskCheck.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        topBar.addSubview(scanButton)
        topBar.addSubview(connectButton)
        topBar.addSubview(showAllCheck)
        topBar.addSubview(maskCheck)
        topBar.addSubview(statusLabel)

        // 表格
        let tableScroll = NSScrollView()
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.borderType = .bezelBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        let cols: [(id: String, title: String, width: CGFloat)] = [
            ("label", "标签", 105),
            ("name", "广播名称", 160),
            ("rssi", "RSSI", 58),
            ("conn", "可连接", 58),
            ("uuids", "服务 UUID", 130),
            ("mfg", "厂商数据(Hex前缀)", 175),
            ("id", "本地ID(后8位)", 100)
        ]
        for c in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            col.title = c.title
            col.width = c.width
            col.minWidth = 48
            tableView.addTableColumn(col)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(connectSelected)
        tableView.target = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableScroll.documentView = tableView
        content.addSubview(tableScroll)

        // 日志区域
        let logScroll = NSScrollView()
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .bezelBorder
        logScroll.translatesAutoresizingMaskIntoConstraints = false

        logView.isEditable = false
        logView.isSelectable = true
        logView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        logView.textColor = .labelColor
        logView.backgroundColor = .textBackgroundColor
        logView.isVerticallyResizable = true
        logView.isHorizontallyResizable = false
        logView.textContainer?.widthTracksTextView = true
        logView.autoresizingMask = [.width]
        logScroll.documentView = logView
        content.addSubview(logScroll)

        // 底部按钮栏
        let bottomBar = NSView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bottomBar)

        let tipLabel = NSTextField(labelWithString: "仅执行只读查询（无写卡、无激活、无圈存）；出现系统配对提示请取消。")
        tipLabel.font = .systemFont(ofSize: 11)
        tipLabel.textColor = .secondaryLabelColor
        tipLabel.translatesAutoresizingMaskIntoConstraints = false

        for btn in [copyButton, clearButton, saveButton] {
            btn.bezelStyle = .rounded
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            bottomBar.addSubview(btn)
        }
        copyButton.action = #selector(copyLog)
        clearButton.action = #selector(clearLog)
        saveButton.action = #selector(saveReport)
        bottomBar.addSubview(tipLabel)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            scanButton.topAnchor.constraint(equalTo: topBar.topAnchor),
            scanButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),

            connectButton.centerYAnchor.constraint(equalTo: scanButton.centerYAnchor),
            connectButton.leadingAnchor.constraint(equalTo: scanButton.trailingAnchor, constant: 10),

            showAllCheck.centerYAnchor.constraint(equalTo: scanButton.centerYAnchor),
            showAllCheck.leadingAnchor.constraint(equalTo: connectButton.trailingAnchor, constant: 16),

            maskCheck.centerYAnchor.constraint(equalTo: scanButton.centerYAnchor),
            maskCheck.leadingAnchor.constraint(equalTo: showAllCheck.trailingAnchor, constant: 12),

            statusLabel.topAnchor.constraint(equalTo: scanButton.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),

            tableScroll.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            tableScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            tableScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210),

            logScroll.topAnchor.constraint(equalTo: tableScroll.bottomAnchor, constant: 10),
            logScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            logScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            logScroll.heightAnchor.constraint(equalTo: tableScroll.heightAnchor, multiplier: 1.05),

            bottomBar.topAnchor.constraint(equalTo: logScroll.bottomAnchor, constant: 8),
            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            bottomBar.heightAnchor.constraint(equalToConstant: 28),

            tipLabel.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            tipLabel.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),

            saveButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            saveButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),

            clearButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),

            copyButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
        ])

        appendLog("ETC 连通与信息读取工具已启动。")
        appendLog("使用步骤：1) 点击“开始扫描对照” -> 2) 静待 10 秒基线倒计时 -> 3) 唤醒 ETC 蓝牙 -> 4) 选中设备并点击“连接选中设备并读取内部信息”。")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildUI()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        stopScan()
        disconnectActive()
    }

    // MARK: 日志工具

    func appendLog(_ message: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let line = "[\(fmt.string(from: Date()))] \(message)\n"
        DispatchQueue.main.async {
            let attr = NSAttributedString(
                string: line,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: NSColor.labelColor
                ]
            )
            self.logView.textStorage?.append(attr)
            self.logView.scrollToEndOfDocument(nil)
        }
    }

    @objc func copyLog() {
        let text = logView.string
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusLabel.stringValue = "日志已复制到剪贴板。"
    }

    @objc func clearLog() {
        logView.string = ""
    }

    @objc func saveReport() {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "etc-ble-log-\(fmt.string(from: Date())).txt"
        let targetDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/ETCInspectorLogs")
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let fileURL = targetDir.appendingPathComponent(fileName)
        do {
            try logView.string.write(to: fileURL, atomically: true, encoding: .utf8)
            statusLabel.stringValue = "已保存报告：\(fileURL.lastPathComponent)"
            appendLog("报告已保存至：\(fileURL.path)")
        } catch {
            statusLabel.stringValue = "保存失败：\(error.localizedDescription)"
            appendLog("保存报告失败：\(error.localizedDescription)")
        }
    }

    // MARK: 扫描控制

    @objc func toggleScan() {
        if isScanning || waitingForBluetoothToScan {
            waitingForBluetoothToScan = false
            stopScan()
            statusLabel.stringValue = "已停止扫描。可选择设备进行连接，或重新扫描。"
            return
        }
        if sessionActive {
            disconnectActive()
        }
        if let m = manager {
            if m.state == .poweredOn {
                beginScan(m)
            } else {
                waitingForBluetoothToScan = true
                centralManagerDidUpdateState(m)
            }
        } else {
            waitingForBluetoothToScan = true
            statusLabel.stringValue = "正在初始化系统蓝牙，请在弹窗中允许蓝牙权限..."
            appendLog("正在初始化 CBCentralManager...")
            manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        }
    }

    func beginScan(_ central: CBCentralManager) {
        waitingForBluetoothToScan = false
        isScanning = true
        isBaselinePhase = true
        devices.removeAll()
        refreshTable()
        scanStartTime = ProcessInfo.processInfo.systemUptime
        scanButton.title = "停止扫描"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        appendLog("开始扫描对照：前 10 秒记录环境基线，随后 50 秒用于唤醒 ETC。")
        updateScanTick()
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.updateScanTick()
        }
    }

    func updateScanTick() {
        guard isScanning else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - scanStartTime
        if elapsed < 10 {
            let left = Int(ceil(10 - elapsed))
            statusLabel.stringValue = "正在记录 10 秒环境基线，请勿按键...（剩余 \(left) 秒，已收 \(devices.count) 个设备）"
        } else if elapsed < 60 {
            if isBaselinePhase {
                isBaselinePhase = false
                let baseCount = devices.values.filter { $0.isBaseline }.count
                appendLog("基线记录完成（共 \(baseCount) 个设备）。请现在唤醒 ETC 蓝牙（双击或长按侧键）！")
                NSSound.beep()
            }
            let left = Int(ceil(60 - elapsed))
            let newCount = devices.values.filter { $0.isNewWakeup }.count
            statusLabel.stringValue = "基线完成！请现在唤醒 ETC 蓝牙（双击/长按侧键）｜剩余 \(left) 秒｜新增 \(newCount) 个"
        } else {
            let newCount = devices.values.filter { $0.isNewWakeup }.count
            let etcCount = devices.values.filter { $0.isEtcClue }.count
            stopScan()
            statusLabel.stringValue = "扫描结束：共发现 \(devices.count) 个设备，ETC线索 \(etcCount) 个，唤醒新增 \(newCount) 个。"
            appendLog("扫描对照结束。总计 \(devices.count) 个设备，ETC线索 \(etcCount) 个，唤醒新增 \(newCount) 个。")
        }
    }

    func stopScan() {
        scanTimer?.invalidate()
        scanTimer = nil
        isScanning = false
        scanButton.title = "开始扫描对照 (10s基线 + 50s唤醒)"
        if let m = manager, m.state == .poweredOn, m.isScanning {
            m.stopScan()
        }
    }

    // MARK: 表格数据源

    @objc func refreshTable() {
        let selectedId = (tableView.selectedRow >= 0 && tableView.selectedRow < visibleDevices.count)
            ? visibleDevices[tableView.selectedRow].id
            : nil
        let showAll = (showAllCheck.state == .on)
        visibleDevices = devices.values.filter { dev in
            showAll || dev.isEtcClue || dev.isNewWakeup || dev.isNearNonApple
        }.sorted { a, b in
            if a.sortRank != b.sortRank { return a.sortRank < b.sortRank }
            if a.rssi != b.rssi { return a.rssi > b.rssi }
            return a.id.uuidString < b.id.uuidString
        }
        tableView.reloadData()
        if let sid = selectedId, let row = visibleDevices.firstIndex(where: { $0.id == sid }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateConnectButtonState()
    }

    func updateConnectButtonState() {
        let row = tableView.selectedRow
        if !sessionActive && row >= 0 && row < visibleDevices.count {
            connectButton.isEnabled = visibleDevices[row].connectable
        } else {
            connectButton.isEnabled = false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleDevices.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateConnectButtonState()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < visibleDevices.count, let colId = tableColumn?.identifier.rawValue else { return nil }
        let dev = visibleDevices[row]
        let cellId = NSUserInterfaceItemIdentifier("cell-\(colId)")
        let field: NSTextField
        if let reused = tableView.makeView(withIdentifier: cellId, owner: self) as? NSTextField {
            field = reused
        } else {
            field = NSTextField(labelWithString: "")
            field.identifier = cellId
            field.lineBreakMode = .byTruncatingTail
            field.font = (colId == "mfg" || colId == "id" || colId == "rssi")
                ? NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
                : NSFont.systemFont(ofSize: 12)
        }

        switch colId {
        case "label":
            field.stringValue = dev.label
            if dev.isEtcClue {
                field.textColor = .systemGreen
            } else if dev.isNewWakeup {
                field.textColor = .systemBlue
            } else {
                field.textColor = .secondaryLabelColor
            }
        case "name":
            field.stringValue = dev.displayName
            field.textColor = .labelColor
        case "rssi":
            field.stringValue = "\(dev.rssi) dBm"
            field.textColor = .labelColor
        case "conn":
            field.stringValue = dev.connectable ? "是" : "否"
            field.textColor = dev.connectable ? .labelColor : .secondaryLabelColor
        case "uuids":
            field.stringValue = dev.services.sorted().joined(separator: ",")
            field.textColor = .labelColor
        case "mfg":
            field.stringValue = dev.manufacturerHex
            field.textColor = .secondaryLabelColor
        case "id":
            field.stringValue = dev.shortId
            field.textColor = .secondaryLabelColor
        default:
            field.stringValue = ""
        }
        return field
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            appendLog("系统蓝牙已就绪。")
            if waitingForBluetoothToScan {
                beginScan(central)
            }
        case .unauthorized:
            waitingForBluetoothToScan = false
            stopScan()
            statusLabel.stringValue = "蓝牙权限未授权。请在系统设置 -> 隐私与安全性 -> 蓝牙 中允许本应用。"
            appendLog("错误：macOS 蓝牙权限未授权。")
        case .poweredOff:
            waitingForBluetoothToScan = false
            stopScan()
            statusLabel.stringValue = "Mac 蓝牙已关闭，请先开启蓝牙。"
            appendLog("错误：Mac 蓝牙处于关闭状态。")
        case .unsupported:
            waitingForBluetoothToScan = false
            stopScan()
            statusLabel.stringValue = "当前环境不支持低功耗蓝牙 (BLE)。"
            appendLog("错误：不支持 BLE。")
        default:
            appendLog("蓝牙状态更新：\(central.state.rawValue)")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        guard isScanning else { return }
        let id = peripheral.identifier
        let rawName = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let rssiVal = RSSI.intValue
        let validRssi = (-127 ... -1).contains(rssiVal) ? rssiVal : -127
        let connectable = (ad[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? false
        let svcs = AdvClassifier.extractServices(ad)
        let mfgData = ad[CBAdvertisementDataManufacturerDataKey] as? Data ?? Data()
        let isApple = mfgData.starts(with: [0x4C, 0x00])
        let mfgPrefix = HexUtil.toHex(mfgData.prefix(8), spaced: true)
        let tag = AdvClassifier.matchEtcName(rawName) ?? AdvClassifier.matchEtcName(peripheral.name ?? "")

        let isNewEntry = (devices[id] == nil)
        if var existing = devices[id] {
            existing.peripheral = peripheral
            if !rawName.isEmpty { existing.name = rawName }
            if validRssi > -127 { existing.rssi = validRssi }
            existing.connectable = existing.connectable || connectable
            existing.services.formUnion(svcs)
            if !mfgPrefix.isEmpty { existing.manufacturerHex = mfgPrefix }
            existing.isApple = existing.isApple || isApple
            if let t = tag { existing.etcTag = t }
            existing.packetCount += 1
            existing.lastSeen = Date()
            devices[id] = existing
        } else {
            let dev = AdvertisedDevice(
                id: id,
                peripheral: peripheral,
                name: rawName,
                rssi: validRssi,
                connectable: connectable,
                services: svcs,
                manufacturerHex: mfgPrefix,
                isApple: isApple,
                isBaseline: isBaselinePhase,
                etcTag: tag,
                packetCount: 1,
                lastSeen: Date()
            )
            devices[id] = dev
            if dev.isEtcClue {
                appendLog("发现 ETC 线索设备：\(dev.displayName) [\(dev.shortId)] RSSI=\(dev.rssi)dBm 服务=\(dev.services.sorted().joined(separator: ",")) \(dev.isNewWakeup ? "(唤醒新增)" : "(基线)")")
            } else if !isBaselinePhase && !isApple {
                appendLog("唤醒阶段新增非 Apple 设备：\(dev.displayName) [\(dev.shortId)] RSSI=\(dev.rssi)dBm 可连接=\(dev.connectable ? "是" : "否") 服务=\(dev.services.sorted().joined(separator: ",")) 厂商=\(mfgPrefix)")
            }
        }
        if isNewEntry || devices[id]!.packetCount % 4 == 0 {
            refreshTable()
        }
    }

    // MARK: 连接与探测流水线

    @objc func connectSelected() {
        let row = tableView.selectedRow
        guard !sessionActive, row >= 0 && row < visibleDevices.count else { return }
        let dev = visibleDevices[row]
        guard let peripheral = dev.peripheral, let m = manager else {
            appendLog("无法连接：设备句柄无效。")
            return
        }
        guard dev.connectable else {
            appendLog("该设备广播标记为不可连接，无法建立 GATT 连接。")
            return
        }

        stopScan()
        sessionActive = true
        activePeripheral = peripheral
        peripheral.delegate = self
        pendingServiceDiscovery = 0
        pendingStandardReads = 0
        discoveredChars.removeAll()
        standardValues.removeAll()
        foundServices.removeAll()
        hasReadStandard = false
        fec7Char = nil
        fec8Char = nil
        airSync.reset()
        airSync.resetSequence()
        obuFrame.resetReassembly()
        obuFrame.resetSequence()
        airSyncHandshakeDone = false
        currentMode = .genvict
        triedInitXgbFallback = false
        txQueue.removeAll()
        isSending = false
        currentStepIndex = -1
        updateConnectButtonState()

        statusLabel.stringValue = "正在连接 \(dev.displayName) [\(dev.shortId)] ..."
        appendLog("========================================")
        appendLog("正在连接目标：\(dev.displayName) [\(dev.shortId)] RSSI=\(dev.rssi)dBm")

        connectTimeout?.cancel()
        let ct = DispatchWorkItem { [weak self] in
            guard let self = self, self.sessionActive else { return }
            self.appendLog("连接或探测超时 (15s)，主动断开。")
            self.disconnectActive()
        }
        connectTimeout = ct
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: ct)
        m.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == activePeripheral, sessionActive else { return }
        connectTimeout?.cancel()
        connectTimeout = nil
        statusLabel.stringValue = "已连接！正在发现全部 GATT 服务与特征..."
        appendLog("BLE 连接已建立，开始全量发现 GATT 服务...")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == activePeripheral else { return }
        connectTimeout?.cancel()
        appendLog("连接失败：\(error?.localizedDescription ?? "未知原因")")
        statusLabel.stringValue = "连接失败。"
        cleanupSession()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == activePeripheral else { return }
        if let err = error {
            appendLog("设备已断开（原因：\(err.localizedDescription)）")
        } else {
            appendLog("设备已正常断开。")
        }
        cleanupSession()
    }

    func disconnectActive() {
        airSyncTimer?.cancel()
        airSyncTimer = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        stepTimeout?.cancel()
        stepTimeout = nil
        if let p = activePeripheral, let m = manager, m.state == .poweredOn {
            m.cancelPeripheralConnection(p)
        }
        cleanupSession()
    }

    func cleanupSession() {
        airSyncTimer?.cancel()
        airSyncTimer = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        stepTimeout?.cancel()
        stepTimeout = nil
        sessionActive = false
        activePeripheral = nil
        txQueue.removeAll()
        isSending = false
        updateConnectButtonState()
    }

    // MARK: CBPeripheralDelegate - 全量服务与特征发现

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == activePeripheral, sessionActive else { return }
        if let error = error {
            appendLog("服务发现失败：\(error.localizedDescription)")
            disconnectActive()
            return
        }
        let svcs = peripheral.services ?? []
        if svcs.isEmpty {
            appendLog("未发现任何 GATT 服务。")
            disconnectActive()
            return
        }
        appendLog("发现 \(svcs.count) 个 GATT 服务：")
        pendingServiceDiscovery = svcs.count
        for s in svcs {
            let sid = s.uuid.uuidString.uppercased()
            foundServices.insert(sid)
            appendLog("  [服务] \(sid)")
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func formatProps(_ p: CBCharacteristicProperties) -> String {
        var list: [String] = []
        if p.contains(.read) { list.append("read") }
        if p.contains(.write) { list.append("write") }
        if p.contains(.writeWithoutResponse) { list.append("writeNoResp") }
        if p.contains(.notify) { list.append("notify") }
        if p.contains(.indicate) { list.append("indicate") }
        return list.isEmpty ? "none" : list.joined(separator: ",")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == activePeripheral, sessionActive else { return }
        pendingServiceDiscovery -= 1
        let sid = service.uuid.uuidString.uppercased()
        if let error = error {
            appendLog("  [服务 \(sid)] 特征发现失败：\(error.localizedDescription)")
        } else {
            for ch in service.characteristics ?? [] {
                let cid = ch.uuid.uuidString.uppercased()
                let key = "\(sid)/\(cid)"
                discoveredChars[key] = ch
                appendLog("    └─ [特征] \(cid)  属性=[\(formatProps(ch.properties))]")
                if sid == "FEE7" && cid == "FEC7" { fec7Char = ch }
                if sid == "FEE7" && cid == "FEC8" { fec8Char = ch }
                if cid == "FEC7" && fec7Char == nil { fec7Char = ch }
                if cid == "FEC8" && fec8Char == nil { fec8Char = ch }
            }
        }
        if pendingServiceDiscovery == 0 {
            beginStandardReads(peripheral)
        }
    }

    func beginStandardReads(_ peripheral: CBPeripheral) {
        var toRead: [CBCharacteristic] = []
        for (key, ch) in discoveredChars {
            let parts = key.split(separator: "/")
            guard parts.count == 2 else { continue }
            let sid = String(parts[0])
            let cid = String(parts[1])
            let isStd = (sid == "180A" && standardCharNames[cid] != nil)
                || (sid == "180F" && cid == "2A19")
                || (sid == "1800" && cid == "2A00")
            if isStd && ch.properties.contains(.read) {
                toRead.append(ch)
            }
        }
        if toRead.isEmpty {
            appendLog("无标准公开可读特征 (1800/180A/180F)。")
            afterStandardReads(peripheral)
            return
        }
        appendLog("开始读取 \(toRead.count) 个标准公开可读特征...")
        pendingStandardReads = toRead.count
        for ch in toRead {
            peripheral.readValue(for: ch)
        }
    }

    func handleStandardValue(_ ch: CBCharacteristic, error: Error?) {
        pendingStandardReads -= 1
        let cid = ch.uuid.uuidString.uppercased()
        let label = standardCharNames[cid] ?? cid
        if let error = error {
            appendLog("  [标准] \(label) (\(cid)) 读取失败：\(error.localizedDescription)")
        } else if let data = ch.value {
            if cid == "2A19", data.count == 1 {
                appendLog("  [标准] 电量: \(data[0])%")
            } else if cid == "2A23" || cid == "2A25" {
                let raw = HexUtil.toHex(data)
                let shown = masked ? HexUtil.maskMiddle(raw, keepPrefix: 2, keepSuffix: 2) : raw
                appendLog("  [标准] \(label): \(shown)")
            } else {
                let text = String(data: data, encoding: .utf8) ?? HexUtil.toHex(data, spaced: true)
                appendLog("  [标准] \(label): \(text)")
            }
        }
        if pendingStandardReads <= 0 && !hasReadStandard {
            hasReadStandard = true
            if let p = activePeripheral { afterStandardReads(p) }
        }
    }

    // MARK: FEE7 AirSync 与 OBU 只读探测

    func afterStandardReads(_ peripheral: CBPeripheral) {
        if let w = fec7Char, let n = fec8Char,
           (n.properties.contains(.notify) || n.properties.contains(.indicate)) {
            appendLog("检测到 FEE7 通道（写: \(w.uuid.uuidString.uppercased()), 通知: \(n.uuid.uuidString.uppercased())）。开启通知并等待 AirSync 握手...")
            statusLabel.stringValue = "已开启 FEC8 通知，等待 AirSync 握手..."
            peripheral.setNotifyValue(true, for: n)
            // 等待 2.5s 若无 2711 握手，仍尝试直接探测 initDevice
            airSyncTimer?.cancel()
            let t = DispatchWorkItem { [weak self] in
                guard let self = self, self.sessionActive, !self.airSyncHandshakeDone else { return }
                self.appendLog("2.5 秒内未收到 AirSync 2711 握手请求，仍尝试直接发送 initDevice 探测...")
                self.startObuReadSequence()
            }
            airSyncTimer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: t)
            return
        }

        // 未见 FEE7，打印其他已知厂商线索
        if foundServices.contains("FEE9") {
            appendLog("提示：发现 FEE9 服务（苏心畅行中对应“聚利 JL”分支），暂未内置其只读指令；上方已完整记录其特征表。")
        } else if discoveredChars.keys.contains(where: { $0.hasSuffix("/FFE1") || $0.hasSuffix("/FFE4") }) {
            appendLog("提示：发现 FFE1/FFE4 特征（对应“成谷 CG”分支），暂未内置其只读指令；上方已完整记录其特征表。")
        } else if foundServices.contains("FF17") {
            appendLog("提示：发现 FF17 服务（开源资料中对应“粤通二代”分支），暂未内置其只读指令；上方已完整记录其特征表。")
        } else {
            appendLog("提示：未发现 FEE7/FEC7/FEC8 通道，上方已列出全部 GATT 服务与特征。")
        }
        finishProbe("GATT 与标准字段探测完成（无 FEE7 通道）。")
    }

    func enqueueWrite(_ data: Data) {
        txQueue.append(data)
        drainTxQueue()
    }

    func enqueueWrites(_ chunks: [Data]) {
        txQueue.append(contentsOf: chunks)
        drainTxQueue()
    }

    func drainTxQueue() {
        guard !isSending, !txQueue.isEmpty, sessionActive,
              let p = activePeripheral, let ch = fec7Char else { return }
        isSending = true
        let packet = txQueue.removeFirst()
        let writeType: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) && !ch.properties.contains(.write)
            ? .withoutResponse
            : .withResponse
        p.writeValue(packet, for: ch, type: writeType)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
            guard let self = self else { return }
            self.isSending = false
            self.drainTxQueue()
        }
    }

    func startObuReadSequence() {
        guard currentStepIndex == -1, sessionActive else { return }
        readSteps = [
            ReadStep(title: "初始化设备信息 (initDevice)", isInit: true, channelGenvict: 0x00, channelXgb: 0x00, apdus: []),
            ReadStep(
                title: "ESAM 系统信息 (00B081001B)",
                isInit: false, channelGenvict: 0x20, channelXgb: 0x20,
                apdus: [HexUtil.fromHex("00A40000023F00")!, HexUtil.fromHex("00B081001B")!]
            ),
            ReadStep(
                title: "ICC 0015 发行文件 (00B095002B)",
                isInit: false, channelGenvict: 0x00, channelXgb: 0x10,
                apdus: [HexUtil.fromHex("00A40000021001")!, HexUtil.fromHex("00B095002B")!]
            ),
            ReadStep(
                title: "ICC 0016 持卡人文件 (00B0960037)",
                isInit: false, channelGenvict: 0x00, channelXgb: 0x10,
                apdus: [HexUtil.fromHex("00A40000023F00")!, HexUtil.fromHex("00B0960037")!]
            ),
            ReadStep(
                title: "ICC 电子钱包余额 (805C000204)",
                isInit: false, channelGenvict: 0x00, channelXgb: 0x10,
                apdus: [HexUtil.fromHex("805C000204")!]
            )
        ]
        appendLog("开始执行 OBU 只读信息探测（当前模式：\(currentMode.displayName)）...")
        advanceStep()
    }

    func advanceStep() {
        stepTimeout?.cancel()
        currentStepIndex += 1
        guard currentStepIndex < readSteps.count else {
            finishProbe("已完成全部只读探测并主动断开连接。")
            return
        }
        sendCurrentStep()
    }

    func sendCurrentStep() {
        guard currentStepIndex >= 0 && currentStepIndex < readSteps.count, sessionActive else { return }
        let step = readSteps[currentStepIndex]
        obuFrame.resetReassembly()
        let innerPayload: Data
        if step.isInit {
            innerPayload = ApduCodec.buildInitPayload(mode: currentMode)
        } else {
            let ch = (currentMode == .genvict) ? step.channelGenvict : step.channelXgb
            innerPayload = ApduCodec.buildCosPayload(mode: currentMode, channel: ch, apdus: step.apdus)
        }
        let frames = obuFrame.encode(innerPayload, mode: currentMode)
        statusLabel.stringValue = "正在读取：\(step.title) ..."
        appendLog(">>> [发送] \(step.title) [\(currentMode.displayName)]")
        for f in frames {
            let chunks = airSync.wrapSendData(f)
            enqueueWrites(chunks)
        }

        stepTimeout?.cancel()
        let t = DispatchWorkItem { [weak self] in
            guard let self = self, self.sessionActive else { return }
            if step.isInit && self.currentMode == .genvict && !self.triedInitXgbFallback {
                self.triedInitXgbFallback = true
                self.currentMode = .xinguobiao
                self.appendLog("金溢 33 帧 initDevice 超时，自动回退尝试新国标 50 帧...")
                self.sendCurrentStep()
                return
            }
            self.appendLog("<<< [超时] \(step.title) 未在 4 秒内收到回复，继续下一步。")
            self.advanceStep()
        }
        stepTimeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: t)
    }

    func handleObuPayload(_ payload: Data) {
        stepTimeout?.cancel()
        guard currentStepIndex >= 0 && currentStepIndex < readSteps.count else { return }
        let step = readSteps[currentStepIndex]
        appendLog("<<< [响应] \(step.title) 原始Hex: \(HexUtil.toHex(payload, spaced: true))")

        if step.isInit {
            appendLog("  设备握手/初始化成功，协议模式确认：\(currentMode.displayName)")
            advanceStep()
            return
        }

        guard payload.count >= 5 else {
            appendLog("  响应长度不足，无法按 APDU TLV 解析。")
            advanceStep()
            return
        }
        let statusByte = payload[1]
        if statusByte != 0x00 {
            appendLog("  通道返回非零状态字节：\(String(format: "0x%02X", statusByte))（可能未插卡、卡未就绪或设备不支持该指令）")
            advanceStep()
            return
        }
        let tlvData = payload.subdata(in: 5..<payload.count)
        let responses = ApduCodec.decodeApduTlv(tlvData)
        if responses.isEmpty {
            appendLog("  未解析出 APDU TLV 条目，原始内容：\(HexUtil.toHex(tlvData, spaced: true))")
            advanceStep()
            return
        }
        for (idx, r) in responses.enumerated() {
            let (body, sw) = EtcParser.stripSW(r)
            appendLog("  APDU[\(idx + 1)] SW=\(sw) Len=\(body.count) Data=\(HexUtil.toHex(body))")
        }
        if let last = responses.last {
            let (body, sw) = EtcParser.stripSW(last)
            if sw == "9000" {
                switch currentStepIndex {
                case 1:
                    if let sys = EtcParser.parseObuSystemInfo(body, masked: masked) {
                        for line in sys.formattedLines() { appendLog(line) }
                    }
                case 2:
                    if let card = EtcParser.parseCard0015(body, masked: masked) {
                        for line in card.formattedLines() { appendLog(line) }
                    }
                case 3:
                    let text = HexUtil.decodeGB18030(body)
                    let shown = masked ? HexUtil.maskMiddle(HexUtil.toHex(body), keepPrefix: 4, keepSuffix: 4) : text
                    appendLog("  持卡人信息（脱敏/摘要）: \(shown)")
                case 4:
                    if let bal = EtcParser.parseBalance(body) {
                        appendLog("  电子钱包余额: \(bal)")
                    }
                default:
                    break
                }
            } else {
                appendLog("  最后一条 APDU 状态字为 \(sw)（非 9000，例如未插卡或文件不可读）。")
            }
        }
        advanceStep()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == activePeripheral, sessionActive else { return }
        if characteristic.uuid.uuidString.uppercased() == "FEC8" {
            if let error = error {
                appendLog("FEC8 通知错误：\(error.localizedDescription)")
                return
            }
            guard let data = characteristic.value, !data.isEmpty else { return }
            let events = airSync.feed(data)
            for event in events {
                switch event {
                case .authReq:
                    appendLog("收到 AirSync 2711 AuthReq，回复 AuthResp...")
                    enqueueWrites(AirSyncCodec.split20(AirSyncCodec.authResponse))
                case .initReq:
                    appendLog("收到 AirSync 2713 InitReq，回复 InitResp...")
                    enqueueWrites(AirSyncCodec.split20(AirSyncCodec.initResponse))
                    airSyncHandshakeDone = true
                    airSyncTimer?.cancel()
                    airSyncTimer = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.startObuReadSequence()
                    }
                case .dataPush(let inner):
                    let (payload, ignored) = obuFrame.feed(inner, mode: currentMode)
                    if ignored {
                        appendLog("收到 OBU 0x96 状态帧（已忽略）。")
                    } else if let p = payload {
                        handleObuPayload(p)
                    }
                case .other(let cmdId, let body):
                    appendLog("收到其他 AirSync 包 cmd=\(String(format: "0x%04X", cmdId)) len=\(body.count)")
                }
            }
            return
        }
        handleStandardValue(characteristic, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == activePeripheral, sessionActive else { return }
        let cid = characteristic.uuid.uuidString.uppercased()
        if let error = error {
            appendLog("开启 \(cid) 通知失败：\(error.localizedDescription)")
        } else {
            appendLog("已\(characteristic.isNotifying ? "开启" : "关闭") \(cid) 通知。")
        }
    }

    func finishProbe(_ summary: String) {
        appendLog(summary)
        appendLog("========================================")
        statusLabel.stringValue = summary
        disconnectActive()
    }
}

// MARK: - 离线自测与 UI 自测

func runSelfTest() {
    // 1. 测试 AirSync 2711 / 2713 / 2712 字节与回复完全匹配 GenvictDataUtil.js
    let air = AirSyncCodec()
    let authReq = HexUtil.fromHex("FE01000827110001")!
    let initReq = HexUtil.fromHex("FE01000827130002")!
    precondition(air.feed(authReq) == [.authReq], "AuthReq 解析失败")
    precondition(air.feed(initReq) == [.initReq], "InitReq 解析失败")
    precondition(HexUtil.toHex(AirSyncCodec.authResponse) == "FE0100124E2100010A06080012024F4B1200")
    precondition(HexUtil.toHex(AirSyncCodec.initResponse) == "FE0100164E2300020A06080012024F4B100018002000")

    // 模拟 2712 推送（含 field 2 的 protobuf）
    let sampleInner = HexUtil.fromHex("33028002A20080")!
    var body = Data([0x0A, 0x00, 0x12, UInt8(sampleInner.count)])
    body.append(sampleInner)
    body.append(contentsOf: [0x18, 0x00])
    var push = Data([0xFE, 0x01, 0x00, UInt8(8 + body.count), 0x27, 0x12, 0x00, 0x03])
    push.append(body)
    // 分成两片喂入验证拼包
    precondition(air.feed(push.subdata(in: 0..<5)).isEmpty)
    let evs = air.feed(push.subdata(in: 5..<push.count))
    precondition(evs == [.dataPush(sampleInner)], "2712 分片拼包失败")

    // 验证 wrapSendData seq 与总长度大端
    air.resetSequence()
    let wrapped = air.wrapSendData(Data([0xAA, 0xBB]))
    let joined = wrapped.reduce(Data(), +)
    precondition(joined[0] == 0xFE && joined[1] == 0x01 && joined[4] == 0x75 && joined[5] == 0x31)
    precondition(joined[6] == 0x00 && joined[7] == 0x03)
    precondition(Int(joined[3]) == joined.count)

    // 2. 测试金溢 33 帧组包、BCC（跳过 0x33）、多包分片与解包
    let codec = ObuFrameCodec()
    let shortFrames = codec.encodeGenvict(Data([0xA2]))
    precondition(shortFrames.count == 1)
    let sf = shortFrames[0]
    precondition(sf[0] == 0x33 && sf[1] == 0x02 && sf[2] == 0x80 && sf[3] == 0x01 && sf[4] == 0xA2)
    let expectedBcc: UInt8 = 0x02 ^ 0x80 ^ 0x01 ^ 0xA2
    precondition(sf[5] == expectedBcc, "金溢 33 帧 BCC 错误")

    let bigPayload = Data(repeating: 0x5A, count: 120)
    let multiFrames = codec.encodeGenvict(bigPayload)
    precondition(multiFrames.count == 2)
    precondition(multiFrames[0][2] == 0x81 && multiFrames[1][2] == 0x00)
    codec.resetReassembly()
    precondition(codec.feed(multiFrames[0], mode: .genvict).payload == nil)
    precondition(codec.feed(multiFrames[1], mode: .genvict).payload == bigPayload)

    // 0x96 过滤
    let statusFrames = codec.encodeGenvict(Data([0x96, 0x01]))
    let sr = codec.feed(statusFrames[0], mode: .genvict)
    precondition(sr.payload == nil && sr.ignoredStatus == true)

    // 3. 测试新国标 50 帧组包与 BCC（包含 0x50）
    let xgbFrames = codec.encodeXinguobiao(Data([0x80]))
    let xf = xgbFrames[0]
    precondition(xf[0] == 0x50 && xf[1] == 0x80 && xf[2] == 0x01 && xf[3] == 0x01 && xf[4] == 0x80)
    let xgbBcc: UInt8 = 0x50 ^ 0x80 ^ 0x01 ^ 0x01 ^ 0x80
    precondition(xf[5] == xgbBcc, "新国标 50 帧 BCC 错误")

    // 4. 测试 APDU TLV 编解码（短包 + 长包）
    let apdus = [HexUtil.fromHex("00A40000023F00")!, HexUtil.fromHex("00B081001B")!]
    let tlv = ApduCodec.encodeApduTlv(apdus)
    precondition(tlv[0] == 0x80)
    let decodedApdus = ApduCodec.decodeApduTlv(tlv)
    precondition(decodedApdus == apdus, "APDU TLV 短包往返失败")

    let cosPkt = ApduCodec.buildCosPayload(mode: .genvict, channel: 0x20, apdus: apdus)
    precondition(cosPkt[0] == 0xA1 && cosPkt[1] == 0x20)
    precondition(Int(cosPkt[2]) == tlv.count && cosPkt[3] == 0x00, "长度必须为小端序 2 字节")

    let longApdu = Data(repeating: 0x11, count: 140)
    let longTlv = ApduCodec.encodeApduTlv([longApdu])
    precondition(longTlv[1] == 0x81)
    precondition(ApduCodec.decodeApduTlv(longTlv) == [longApdu])

    // 5. 测试只读解析器（明文与脱敏）
    var sysBuf = Data(repeating: 0x00, count: 27)
    sysBuf.replaceSubrange(0..<4, with: [0xBD, 0xAD, 0xCB, 0xD5]) // GBK "江苏"
    sysBuf.replaceSubrange(4..<8, with: [0x32, 0x01, 0x00, 0x01])
    sysBuf[8] = 0x01
    sysBuf[9] = 0x40
    sysBuf.replaceSubrange(10..<18, with: [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])
    sysBuf.replaceSubrange(18..<22, with: [0x20, 0x24, 0x05, 0x16])
    sysBuf.replaceSubrange(22..<26, with: [0x20, 0x34, 0x05, 0x16])
    sysBuf[26] = 0x00
    let sysMasked = EtcParser.parseObuSystemInfo(sysBuf, masked: true)!
    let sysPlain = EtcParser.parseObuSystemInfo(sysBuf, masked: false)!
    precondition(sysMasked.issuerName == "江苏" && sysMasked.contractSerial == "1122****7788")
    precondition(sysPlain.contractSerial == "1122334455667788" && sysPlain.signedDate == "2024-05-16")

    var cardBuf = Data(repeating: 0x00, count: 43)
    cardBuf.replaceSubrange(0..<4, with: [0xBD, 0xAD, 0xCB, 0xD5])
    cardBuf[8] = 23
    cardBuf[9] = 0x20
    cardBuf.replaceSubrange(10..<20, with: [0x22, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x99])
    cardBuf.replaceSubrange(28..<32, with: [0xCB, 0xD5, 0x41, 0x31]) // "苏A1"
    let cardMasked = EtcParser.parseCard0015(cardBuf, masked: true)!
    precondition(cardMasked.cardTypeDesc.contains("记账卡") && cardMasked.cardNumber == "2201****0899")
    precondition(EtcParser.parseBalance(Data([0x00, 0x00, 0x27, 0x10]))!.hasPrefix("100.00 元"))

    // 6. 测试广播分类
    precondition(AdvClassifier.matchEtcName("GV_BT_WX_12345678") == "金溢类")
    precondition(AdvClassifier.matchEtcName("WanJi_OBU") == "万集类")
    precondition(AdvClassifier.matchEtcName("AirPods Pro") == nil)
    let dev = AdvertisedDevice(
        id: UUID(), peripheral: nil, name: "", rssi: -55, connectable: true,
        services: ["FEE7"], manufacturerHex: "", isApple: false, isBaseline: false,
        etcTag: nil, packetCount: 1, lastSeen: Date()
    )
    precondition(dev.isEtcClue && dev.isNewWakeup && dev.label == "ETC线索·新增")

    print("PASS protocol (AirSync/33/50/TLV), parsers (masked+plain), and advertisement classification.")
}

func runUiTest() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let ui = InspectorApp()
    ui.buildUI()
    ui.devices[UUID()] = AdvertisedDevice(
        id: UUID(), peripheral: nil, name: "GV_BT_WX_TEST", rssi: -50, connectable: true,
        services: ["FEE7"], manufacturerHex: "01 02", isApple: false, isBaseline: false,
        etcTag: "金溢类", packetCount: 1, lastSeen: Date()
    )
    ui.refreshTable()
    precondition(ui.visibleDevices.count == 1)
    precondition(ui.numberOfRows(in: ui.tableView) == 1)
    precondition(ui.manager == nil)
    print("PASS UI construction and table refresh without Bluetooth access.")
}

if CommandLine.arguments.contains("--self-test") {
    runSelfTest()
} else if CommandLine.arguments.contains("--ui-test") {
    runUiTest()
} else {
    let app = NSApplication.shared
    let delegate = InspectorApp()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
