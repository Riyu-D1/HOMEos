import Foundation
import HomeCore

/// Persistence boundary for app-local favourite devices.
///
/// Contract gap: HomeCore currently has no favourite-device model or synchronization
/// contract. Favourites are therefore deliberately app-local in this milestone. They
/// are not backend state, are not synchronized, and may refer to devices that later
/// disappear; filtering helpers must tolerate those stale IDs.
public protocol DeviceFavouritesPersisting: Sendable {
    func loadFavouriteDeviceIDs() -> Set<DeviceID>
    func saveFavouriteDeviceIDs(_ ids: Set<DeviceID>)
}

/// UserDefaults-backed favourites persistence. Only opaque device IDs are stored here;
/// no credentials or sensitive household data may be written to this store.
public struct UserDefaultsDeviceFavouritesStore: DeviceFavouritesPersisting, @unchecked Sendable {
    public static let defaultKey = "homeos.favouriteDeviceIDs"

    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = UserDefaultsDeviceFavouritesStore.defaultKey) {
        self.userDefaults = userDefaults
        self.key = key
    }

    public func loadFavouriteDeviceIDs() -> Set<DeviceID> {
        let rawValues = userDefaults.stringArray(forKey: key) ?? []
        return Set(rawValues.filter { !$0.isEmpty }.map { DeviceID(rawValue: $0) })
    }

    public func saveFavouriteDeviceIDs(_ ids: Set<DeviceID>) {
        userDefaults.set(ids.map(\.rawValue).sorted(), forKey: key)
    }
}
