import CommuteCore
import Foundation

// pack-schedule <GTFS folder, or on a Mac its zip> <output file>
guard CommandLine.arguments.count == 3 else { fatalError("usage: pack-schedule <gtfs> <output>") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
#if canImport(Darwin)
// The zip goes through the code the iPhone updates its Schedule with, so every build tests it.
var schedule = input.pathExtension == "zip" ? try Schedule(gtfsZip: Data(contentsOf: input)) : try Schedule(gtfs: input)
#else
var schedule = try Schedule(gtfs: input)
#endif
schedule.asOf = .now
let data = try schedule.packed()
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("Packed \(schedule.stations.count) stations, \(schedule.days.lowerBound) to \(schedule.days.upperBound), \(data.count / 1024) KB")
