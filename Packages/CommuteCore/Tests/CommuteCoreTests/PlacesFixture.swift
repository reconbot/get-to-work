@testable import CommuteCore

extension Places {
    init(home: Place? = nil, work: Place? = nil) {
        self.init()
        (self.home, self.work) = (home, work)
    }

    var home: Place? { get { self[.home] } set { set(.home, newValue) } }
    var work: Place? { get { self[.work] } set { set(.work, newValue) } }

    private mutating func set(_ role: Place.Role, _ place: Place?) {
        saved.removeAll { if case .address(let old) = $0 { old.role == role } else { false } }
        guard var place else { return }
        (place.role, place.name) = (role, role.name)
        saved.insert(.address(place), at: role == .home ? 0 : saved.count)
    }
}
