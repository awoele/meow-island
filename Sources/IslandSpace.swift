import AppKit

/// Keeps the island out of Mission Control's window shuffle.
///
/// Mission Control (three-finger swipe up) hides every ordinary window for ~0.17 s while it zooms
/// into the overview, and again on the way out - with the island that reads as a flash. Windows
/// placed in their own SkyLight space with an absolute level are composited above that animation.
/// The symbols are private, so they are looked up at runtime; if any is missing nothing happens and
/// the panel simply behaves like a normal high-level window.
@MainActor
enum IslandSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SpaceSetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias SpacesOp = @convention(c) (Int32, CFArray) -> Int32
    private typealias WindowsToSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private static var space: UInt64 = 0
    private static var connection: Int32 = 0
    private static var addWindows: WindowsToSpaces?
    private static var attached: Set<Int> = []

    private static func load<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static func prepare() -> Bool {
        if space != 0 { return true }
        guard let main = load("CGSMainConnectionID", MainConnection.self),
              let create = load("CGSSpaceCreate", SpaceCreate.self),
              let setLevel = load("CGSSpaceSetAbsoluteLevel", SpaceSetLevel.self),
              let show = load("CGSShowSpaces", SpacesOp.self),
              let add = load("CGSAddWindowsToSpaces", WindowsToSpaces.self) else { return false }
        let cid = main()
        let sid = create(cid, 1, nil)
        guard sid != 0 else { return false }
        _ = setLevel(cid, sid, 100)
        _ = show(cid, [NSNumber(value: sid)] as CFArray)
        connection = cid
        space = sid
        addWindows = add
        return true
    }

    /// Moves the window into the island space. Safe to call repeatedly (e.g. after re-showing).
    static func attach(_ window: NSWindow) {
        guard window.windowNumber > 0, !attached.contains(window.windowNumber), prepare(), let add = addWindows else { return }
        _ = add(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
        attached.insert(window.windowNumber)
    }
}
