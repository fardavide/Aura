import Foundation
import Testing

import CamerasEntities
import CommonKeychain
import SettingsDomain
import TestDoubles
@testable import SettingsData

struct DefaultSettingsRepositoryTests {

    @Test func `given a chosen icon and seasonal icons off when opening settings again then both are restored`() {
        // given
        let scenario = Scenario()
        let settings = AppIconSettings(selection: .daylight, usesSeasonalIcons: false)
        scenario.sut.saveAppIconSettings(settings)

        // when
        let restored = DefaultSettingsRepository(defaults: scenario.defaults, keychain: FakeKeychainStore())

        // then
        #expect(restored.loadAppIconSettings() == settings)
    }

    @Test func `given live ports on both routes when saving and loading then they round trip without extra hosts`() {
        // given
        let scenario = Scenario()
        let settings = ConnectionSettings(
            remote: ServerAddress(scheme: .https, host: "frigate.example.net", port: 8971),
            local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000),
            remoteLive: LiveConnectionSettings(scheme: .https, port: 8443),
            localLive: LiveConnectionSettings(scheme: .http, port: 1984),
            username: "operator",
            password: "secret"
        )

        // when
        scenario.sut.saveConnection(settings)

        // then
        #expect(scenario.sut.loadConnection() == settings)
    }

    @Test func `given saved live configurations when they are removed then neither returns`() {
        // given
        let scenario = Scenario()
        scenario.sut.saveConnection(ConnectionSettings(
            remote: ServerAddress(scheme: .https, host: "frigate.example.net", port: 8971),
            local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000),
            remoteLive: LiveConnectionSettings(scheme: .https, port: 8443),
            localLive: LiveConnectionSettings(scheme: .http, port: 1984),
            username: "operator",
            password: "secret"
        ))

        // when
        scenario.sut.saveConnection(connection(local: nil))

        // then
        #expect(scenario.sut.loadConnection() == connection(local: nil))
    }

    @Test func `given distinct live configurations when saving and loading then the connection round-trips`() {
        // given
        let scenario = Scenario()
        let settings = ConnectionSettings(
            remote: ServerAddress(scheme: .https, host: "frigate.example.net", port: 8_971),
            local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000),
            remoteLive: LiveConnectionSettings(scheme: .https, port: 8443),
            localLive: LiveConnectionSettings(scheme: .http, port: 1984),
            username: "operator",
            password: "stream-secret"
        )

        // when
        scenario.sut.saveConnection(settings)
        let loaded = scenario.sut.loadConnection()

        // then
        #expect(loaded == settings)
    }

    @Test func `given a saved connection when loading then it round-trips`() {
        // given
        let scenario = Scenario()
        scenario.sut.saveConnection(connection(
            local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000)
        ))

        // when
        let loaded = scenario.sut.loadConnection()

        // then
        #expect(loaded == connection(local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000)))
    }

    @Test func `given no local address when loading then only the remote one comes back`() {
        // given — also the shape of every install that predates the local address
        let scenario = Scenario()
        scenario.sut.saveConnection(connection(local: nil))

        // when - then
        #expect(scenario.sut.loadConnection()?.local == nil)
        #expect(scenario.sut.loadConnection()?.remote?.host == "frigate.ts.net")
    }

    @Test func `given only a local address in preferences when loading then the connection is restored`() {
        // given
        let scenario = Scenario()
        let local = ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000)
        scenario.sut.saveConnection(connection(local: local))
        scenario.defaults.removeObject(forKey: "connection.host")

        // when
        let restored = scenario.sut.loadConnection()

        // then
        #expect(restored?.local == local)
        #expect(restored?.remote == nil)
    }

    @Test func `given a saved local address when it is removed then it does not come back`() {
        // given
        let scenario = Scenario()
        scenario.sut.saveConnection(connection(
            local: ServerAddress(scheme: .http, host: "192.168.1.50", port: 5000)
        ))

        // when
        scenario.sut.saveConnection(connection(local: nil))

        // then
        #expect(scenario.sut.loadConnection()?.local == nil)
    }

    @Test func `given a password when saving then it is kept in the keychain not user defaults`() {
        // given
        let scenario = Scenario()
        scenario.sut.saveConnection(
            ConnectionSettings(
                remote: ServerAddress(scheme: .http, host: "h", port: 5000),
                local: nil,
                remoteLive: nil,
                localLive: nil,
                username: nil,
                password: "secret"
            )
        )

        // when — a repository over the same defaults but a fresh keychain
        let withoutKeychain = DefaultSettingsRepository(
            defaults: scenario.defaults, keychain: FakeKeychainStore()
        )

        // then — password came only from the keychain
        #expect(scenario.sut.loadConnection()?.password == "secret")
        #expect(withoutKeychain.loadConnection()?.password == nil)
    }

    @Test func `given nothing saved when loading the connection then it is nil`() {
        #expect(Scenario().sut.loadConnection() == nil)
    }

    @Test func `given no saved theme when loading then it defaults to system`() {
        #expect(Scenario().sut.loadTheme() == .system)
    }

    @Test func `given no saved camera order when loading then it is empty`() {
        #expect(Scenario().sut.loadCameraOrder() == [])
    }

    @Test func `given a saved camera order when loading then it round-trips`() {
        // given
        let scenario = Scenario()

        // when
        scenario.sut.saveCameraOrder([CameraName("yard"), CameraName("front door")])

        // then
        #expect(scenario.sut.loadCameraOrder() == [CameraName("yard"), CameraName("front door")])
    }

    @Test func `given a saved camera order when observing then the current order is emitted first`() async {
        // given
        let scenario = Scenario()
        scenario.sut.saveCameraOrder([CameraName("yard")])

        // when
        var iterator = scenario.sut.observeCameraOrder().makeAsyncIterator()

        // then
        #expect(await iterator.next() == [CameraName("yard")])
    }

    @Test func `given an observer when a new order is saved then it is emitted`() async {
        // given
        let scenario = Scenario()
        var iterator = scenario.sut.observeCameraOrder().makeAsyncIterator()
        _ = await iterator.next()

        // when
        scenario.sut.saveCameraOrder([CameraName("front door")])

        // then
        #expect(await iterator.next() == [CameraName("front door")])
    }

    @Test func `given nothing saved when loading the dynamic camera order then it is on`() {
        #expect(Scenario().sut.loadDynamicCameraOrder() == true)
    }

    @Test func `given the dynamic camera order turned off when loading then it round-trips`() {
        // given
        let scenario = Scenario()

        // when
        scenario.sut.saveDynamicCameraOrder(false)

        // then
        #expect(scenario.sut.loadDynamicCameraOrder() == false)
    }

    @Test func `given an observer when the dynamic camera order is turned off then it is emitted`() async {
        // given
        let scenario = Scenario()
        var iterator = scenario.sut.observeDynamicCameraOrder().makeAsyncIterator()
        _ = await iterator.next()

        // when
        scenario.sut.saveDynamicCameraOrder(false)

        // then
        #expect(await iterator.next() == false)
    }

    @Test func `given a preview mode was saved when a new settings repository observes it then it receives the saved mode first`() async {
        // given
        let scenario = Scenario()
        scenario.sut.saveCameraPreviewMode(.live)

        // when
        let restored = DefaultSettingsRepository(defaults: scenario.defaults, keychain: FakeKeychainStore())
        var iterator = restored.observeCameraPreviewMode().makeAsyncIterator()

        // then
        #expect(await iterator.next() == .live)
    }

    @Test func `given the saved one-second option when observing preview mode then it becomes the half-second option`() async {
        // given
        let scenario = Scenario()
        scenario.defaults.set("everySecond", forKey: "cameraPreviewMode")

        // when
        var iterator = scenario.sut.observeCameraPreviewMode().makeAsyncIterator()

        // then
        #expect(await iterator.next() == .everyHalfSecond)
    }

    @Test func `given camera playback was muted when settings are reopened then the first observed value is muted`() async throws {
        // given
        let scenario = Scenario()
        defer { scenario.defaults.removePersistentDomain(forName: scenario.suiteName) }
        await scenario.sut.toggleCameraPlaybackMute()

        // when
        let defaults = try #require(UserDefaults(suiteName: scenario.suiteName))
        let restored = DefaultSettingsRepository(defaults: defaults, keychain: FakeKeychainStore())
        var iterator = restored.observeCameraPlaybackMuted().makeAsyncIterator()

        // then
        #expect(await iterator.next() == true)
    }

    @MainActor
    @Test func `given two mute requests before the player updates then playback returns to its original state`() async {
        // given
        let scenario = Scenario()
        defer { scenario.defaults.removePersistentDomain(forName: scenario.suiteName) }
        var updates = scenario.sut.observeCameraPlaybackMuted().makeAsyncIterator()
        #expect(await updates.next() == false)

        // when
        scenario.sut.toggleCameraPlaybackMute()
        scenario.sut.toggleCameraPlaybackMute()

        // then
        #expect(await updates.next() == false)
    }

    @Test func `given a saved theme when loading then it round-trips`() {
        // given
        let scenario = Scenario()

        // when
        scenario.sut.saveTheme(.dark)

        // then
        #expect(scenario.sut.loadTheme() == .dark)
    }
}

private func connection(local: ServerAddress?) -> ConnectionSettings {
    ConnectionSettings(
        remote: ServerAddress(scheme: .https, host: "frigate.ts.net", port: 8_971),
        local: local,
        remoteLive: nil,
        localLive: nil,
        username: "admin",
        password: "secret"
    )
}

private struct Scenario {
    let suiteName = "SettingsDataTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    let sut: DefaultSettingsRepository

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        sut = DefaultSettingsRepository(defaults: defaults, keychain: FakeKeychainStore())
    }
}
