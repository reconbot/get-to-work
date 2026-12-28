import CommuteCore
import Foundation

// pack-schedule [--first-format | --small <file without the city's buses>] <output file> <system>=<GTFS folder>...
var arguments = CommandLine.arguments.dropFirst()
var small: String?
let isFirstFormat = arguments.first == "--first-format"
if isFirstFormat { arguments = arguments.dropFirst() }
if arguments.first == "--small" { (small, arguments) = (arguments.dropFirst().first, arguments.dropFirst(2)) }
let inputs = arguments.dropFirst().map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
guard let output = arguments.first, !inputs.isEmpty, inputs.allSatisfy({ $0.count == 2 && System(rawValue: $0[0]) != nil }) else {
    fatalError("usage: pack-schedule [--first-format | --small <file>] <output> <\(System.allCases.map(\.rawValue).joined(separator: "|"))>=<gtfs>...")
}

// One given several times has its Schedule in that many parts.
let schedules = try System.allCases.compactMap { system in
    let folders = inputs.filter { $0[0] == system.rawValue }.map { URL(fileURLWithPath: $0[1]) }
    return folders.isEmpty ? nil : try Schedule(gtfs: folders, of: system)
}
var schedule = schedules.count == 1 ? schedules[0] : try Schedule(merging: schedules)
schedule.asOf = .now
let data = try isFirstFormat ? schedule.packedForFirstVersions() : schedule.packed()
try data.write(to: URL(fileURLWithPath: output))
if let small { try schedule.withoutCityBuses()?.packed().write(to: URL(fileURLWithPath: small)) }
print("Packed \(schedule.stations.count) stations, \(schedule.days.lowerBound) to \(schedule.days.upperBound), \(data.count / 1024) KB")
