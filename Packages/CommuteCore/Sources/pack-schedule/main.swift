import CommuteCore
import Foundation

// pack-schedule <output file> <system>=<GTFS folder, or on a Mac its zip>...
let arguments = CommandLine.arguments.dropFirst()
let inputs = arguments.dropFirst().map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
guard let output = arguments.first, !inputs.isEmpty, inputs.allSatisfy({ $0.count == 2 && System(rawValue: $0[0]) != nil }) else {
    fatalError("usage: pack-schedule <output> <\(System.allCases.map(\.rawValue).joined(separator: "|"))>=<gtfs>...")
}

func read(_ input: URL, of system: System) throws -> Schedule {
    #if canImport(Darwin)
    // The zip goes through the code the iPhone updates its Schedule with, so every build tests it.
    if input.pathExtension == "zip" { return try Schedule(gtfsZip: Data(contentsOf: input), of: system) }
    #endif
    return try Schedule(gtfs: input, of: system)
}

let schedules = try inputs.map { try read(URL(fileURLWithPath: $0[1]), of: System(rawValue: $0[0])!) }
var schedule = schedules.count == 1 ? schedules[0] : try Schedule(merging: schedules)
schedule.asOf = .now
let data = try schedule.packed()
try data.write(to: URL(fileURLWithPath: output))
print("Packed \(schedule.stations.count) stations, \(schedule.days.lowerBound) to \(schedule.days.upperBound), \(data.count / 1024) KB")
