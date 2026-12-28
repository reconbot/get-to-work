/// Where a straight line isn't a walk: the city's rivers, down the middle. Without them the Roosevelt Island
/// subway was "about an 11 min walk" from York Avenue, across the East River.
///
/// A few bridges do have a footpath, but the way round by one is longer than the guesses these are for. Checked
/// against the city's bus stops, whose IDs begin with their borough: of the pairs within 450 metres, every one with a
/// river between is caught, and none on the same bank is.
enum Water {
    private static let rivers: [[(latitude: Double, longitude: Double)]] = [
        // The East River, west of Roosevelt Island, then the Harlem River.
        [(40.690, -74.022), (40.7005, -74.0045), (40.7061, -73.9969), (40.7075, -73.9908), (40.7085, -73.977), (40.7136, -73.9724),
         (40.720, -73.9685), (40.732, -73.9675), (40.744, -73.965), (40.7515, -73.962), (40.7578, -73.957), (40.7603, -73.9548),
         (40.7645, -73.950), (40.769, -73.946), (40.7755, -73.9395), (40.7833, -73.940), (40.7885, -73.9375), (40.7955, -73.930),
         (40.8015, -73.929), (40.8042, -73.9297), (40.8073, -73.9327), (40.811, -73.9335), (40.8137, -73.935), (40.8197, -73.933),
         (40.8283, -73.934), (40.8423, -73.930), (40.8454, -73.928), (40.8628, -73.915), (40.8735, -73.911), (40.8777, -73.922), (40.878, -73.928)],
        // East of Roosevelt Island, and past Astoria.
        [(40.744, -73.965), (40.749, -73.959), (40.7557, -73.952), (40.7605, -73.9475), (40.768, -73.941), (40.7755, -73.9395),
         (40.779, -73.929), (40.785, -73.923), (40.790, -73.915)],
        // Newtown Creek.
        [(40.732, -73.9675), (40.7375, -73.962), (40.7395, -73.953), (40.7365, -73.942), (40.7275, -73.9285)],
    ]

    static func isBetween(_ a: Coordinate, _ b: Coordinate) -> Bool {
        let (a, b) = ((a.latitude, a.longitude), (b.latitude, b.longitude))
        // Which side of the line from `p` to `q` it's on.
        func isLeft(_ r: (Double, Double), of p: (Double, Double), _ q: (Double, Double)) -> Bool {
            (q.0 - p.0) * (r.1 - p.1) - (q.1 - p.1) * (r.0 - p.0) > 0
        }
        return rivers.contains { river in
            zip(river, river.dropFirst()).contains { c, d in isLeft(c, of: a, b) != isLeft(d, of: a, b) && isLeft(a, of: c, d) != isLeft(b, of: c, d) }
        }
    }
}
