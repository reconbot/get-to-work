import CommuteCore
import Foundation
import Testing

@Suite struct CrashReportTests {
    /// The shape of MXDiagnosticPayload.jsonRepresentation(), with made-up values.
    private let crash = Data("""
        {"timeStampBegin":"2026-12-23 22:00:00","timeStampEnd":"2026-12-23 22:41:00","crashDiagnostics":[{"version":"1.0.0",
        "diagnosticMetaData":{"appVersion":"0.3.0","appBuildVersion":"9.1","osVersion":"iPhone OS 27.2 (24C5)","signal":5,"exceptionType":6,
          "objectiveCexceptionReason":{"exceptionName":"NSRangeException"}},
        "callStackTree":{"callStackPerThread":true,"callStacks":[
          {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"idle","binaryUUID":"C","offsetIntoBinaryTextSegment":1,"address":2}]},
          {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"libswiftCore.dylib","binaryUUID":"A","offsetIntoBinaryTextSegment":255,"address":4351,
            "subFrames":[{"binaryName":"GetToWork","binaryUUID":"B","offsetIntoBinaryTextSegment":74565,"address":4295041861}]}]}]}}]}
        """.utf8)

    @Test func aCrashReadsAsItsCauseAndTheThreadThatCrashed() {
        #expect(CrashReport.text(metricKit: crash) == """
            crash, between 2026-12-23 22:00:00 and 2026-12-23 22:41:00
            appBuildVersion: 9.1
            appVersion: 0.3.0
            exceptionType: 6
            objectiveCexceptionReason.exceptionName: NSRangeException
            osVersion: iPhone OS 27.2 (24C5)
            signal: 5
            0 libswiftCore.dylib + 0xff
            1 GetToWork + 0x12345
            GetToWork is B
            libswiftCore.dylib is A

            """)
    }

    @Test func everyDiagnosticInThePayloadIsThere() throws {
        let text = try #require(CrashReport.text(metricKit: Data("""
            {"hangDiagnostics":[{"diagnosticMetaData":{"hangDuration":"3 sec"}}],"crashDiagnostics":[{"diagnosticMetaData":{"signal":9}}]}
            """.utf8)))
        #expect(text == "crash\nsignal: 9\n\nhang\nhangDuration: 3 sec\n")
    }

    @Test func aBottomlessStackIsCutShort() throws {
        var frame = #"{"binaryName":"GetToWork","offsetIntoBinaryTextSegment":16}"#
        for _ in 0..<150 { frame = #"{"binaryName":"GetToWork","offsetIntoBinaryTextSegment":16,"subFrames":[\#(frame)]}"# }
        let json = #"{"crashDiagnostics":[{"callStackTree":{"callStacks":[{"callStackRootFrames":[\#(frame)]}]}}]}"#
        let lines = try #require(CrashReport.text(metricKit: Data(json.utf8))).split(separator: "\n")
        #expect(lines.contains("99 GetToWork + 0x10"))
        #expect(lines.last == "51 more frames")
    }

    @Test func anythingElseIsNoReport() {
        #expect(CrashReport.text(metricKit: Data("nonsense".utf8)) == nil)
        #expect(CrashReport.text(metricKit: Data("{}".utf8)) == nil)
    }
}
