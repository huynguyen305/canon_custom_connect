import Foundation

/// Canon EOS vendor extensions to PTP.
///
/// Operation codes are copied from libmtp/libgphoto2 `ptp.h` (shared header).
/// Event codes, event payload offsets and some property codes come from libgphoto2's
/// Canon EOS driver. None of these are published by Canon, and none has been tested
/// against a real EOS RP by this project yet. Treat every value as "verify on device".
public enum CanonOp {
    public static let getStorageIDs: UInt16 = 0x9101
    public static let getStorageInfo: UInt16 = 0x9102
    public static let getObjectInfo: UInt16 = 0x9103
    public static let getObject: UInt16 = 0x9104
    public static let deleteObject: UInt16 = 0x9105
    public static let getPartialObject: UInt16 = 0x9107
    public static let getDeviceInfoEx: UInt16 = 0x9108
    public static let getObjectInfoEx: UInt16 = 0x9109
    public static let getThumbEx: UInt16 = 0x910A
    public static let remoteRelease: UInt16 = 0x910F
    public static let setDevicePropValueEx: UInt16 = 0x9110
    public static let getRemoteMode: UInt16 = 0x9113
    public static let setRemoteMode: UInt16 = 0x9114
    public static let setEventMode: UInt16 = 0x9115
    public static let getEvent: UInt16 = 0x9116
    public static let transferComplete: UInt16 = 0x9117
    public static let cancelTransfer: UInt16 = 0x9118
    public static let pcHDDCapacity: UInt16 = 0x911A
    public static let setUILock: UInt16 = 0x911B
    public static let resetUILock: UInt16 = 0x911C
    public static let keepDeviceOn: UInt16 = 0x911D
    public static let bulbStart: UInt16 = 0x9125
    public static let bulbEnd: UInt16 = 0x9126
    public static let requestDevicePropValue: UInt16 = 0x9127
    public static let remoteReleaseOn: UInt16 = 0x9128
    public static let remoteReleaseOff: UInt16 = 0x9129
    public static let getPartialObjectEx: UInt16 = 0x912C
    public static let initiateViewfinder: UInt16 = 0x9151
    public static let terminateViewfinder: UInt16 = 0x9152
    public static let getViewFinderData: UInt16 = 0x9153
    public static let doAf: UInt16 = 0x9154
    public static let driveLens: UInt16 = 0x9155
    public static let zoom: UInt16 = 0x9158
    public static let zoomPosition: UInt16 = 0x9159
    public static let setLiveAfFrame: UInt16 = 0x915A
    public static let touchAfPosition: UInt16 = 0x915B
    public static let afCancel: UInt16 = 0x9160
    /// Asks the camera to report its electronic level (1 = on, 0 = off). Code from libgphoto2;
    /// where the camera puts the roll and pitch values is not documented yet.
    public static let setRequestRollingPitchingLevel: UInt16 = 0x913E
}

/// Standard PTP operations we also use.
public enum PTPOp {
    public static let getDeviceInfo: UInt16 = 0x1001
    public static let openSession: UInt16 = 0x1002
    public static let closeSession: UInt16 = 0x1003
    public static let getStorageIDs: UInt16 = 0x1004
    public static let getObjectHandles: UInt16 = 0x1007
    public static let getObjectInfo: UInt16 = 0x1008
    public static let getObject: UInt16 = 0x1009
    public static let getThumb: UInt16 = 0x100A
}

public enum CanonEvent {
    public static let requestGetEvent: UInt32 = 0xC101
    public static let objectAddedEx: UInt32 = 0xC181
    public static let objectRemoved: UInt32 = 0xC182
    public static let requestGetObjectInfoEx: UInt32 = 0xC183
    public static let storageStatusChanged: UInt32 = 0xC184
    public static let storageInfoChanged: UInt32 = 0xC185
    public static let requestObjectTransfer: UInt32 = 0xC186
    public static let objectInfoChangedEx: UInt32 = 0xC187
    public static let objectContentChanged: UInt32 = 0xC188
    public static let propValueChanged: UInt32 = 0xC189
    public static let availListChanged: UInt32 = 0xC18A
    public static let cameraStatusChanged: UInt32 = 0xC18B
    public static let willSoonShutdown: UInt32 = 0xC18D
    /// 64-bit variants used by newer bodies (libgphoto2). Layout assumed to match the
    /// 32-bit one with a 64-bit size; parsed defensively.
    public static let objectAddedEx64: UInt32 = 0xC1A7
    public static let requestObjectTransferEx64: UInt32 = 0xC1A9
}

public enum CanonProp: UInt32, CaseIterable {
    case aperture = 0xD101
    case shutterSpeed = 0xD102
    case iso = 0xD103
    case exposureCompensation = 0xD104
    case autoExposureMode = 0xD105
    case driveMode = 0xD106
    case meteringMode = 0xD107
    case focusMode = 0xD108
    case whiteBalance = 0xD109
    case colorTemperature = 0xD10A
    case pictureStyle = 0xD110
    case captureDestination = 0xD11C
    case imageFormat = 0xD120
    case availableShots = 0xD11B
    case batteryPower = 0xD111
    /// Mode dial position on newer bodies (libgphoto2 "AutoExposureModeDial"). Assumed to use
    /// the same numbering as 0xD105.
    case autoExposureModeDial = 0xD138
    case evfOutputDevice = 0xD1B0
    case evfMode = 0xD1B1
    /// Auto power off in seconds (RP: 30, 60, 180, 300, 600; 0 = never).
    case autoPowerOff = 0xD114
    /// Live view AF method (libgphoto2 "LvAfSystem"): face + tracking, zone, 1-point, ...
    case afMethod = 0xD1BA
    /// Battery detail block on newer bodies; format unknown, only logged.
    case batteryInfo = 0xD1A6
    /// Continuous AF on or off (libgphoto2 "ContinousAFMode").
    case continuousAF = 0xD1C9
}

/// Where the camera stores a shot. Values per libgphoto2's "capturetarget" handling;
/// `.both` is an assumption (bitwise card | host) and is marked experimental in the UI.
public enum CanonCaptureDestination: UInt32 {
    case card = 2
    case host = 4
    case both = 6
}

/// EVF output device bit flags (libgphoto2): 1 = camera LCD/EVF, 2 = host (PC).
public enum CanonEVFOutput: UInt32 {
    case camera = 1
    case host = 2
    case both = 3
}

public enum CanonRelease {
    /// RemoteReleaseOn param 1: 1 = half press (focus), 2 = full press, 3 = full press incl. half.
    public static let halfPress: UInt32 = 1
    public static let fullPress: UInt32 = 3
    /// RemoteReleaseOn param 2: 0 = autofocus before release, 1 = release without AF.
    public static let withAF: UInt32 = 0
    public static let withoutAF: UInt32 = 1
}

/// Common PTP object formats. Canon RAW codes come from libgphoto2.
public enum ObjectFormat {
    public static let jpeg: UInt16 = 0x3801
    public static let canonCR2: UInt16 = 0xB103
    public static let canonCR3: UInt16 = 0xB108
    public static let canonMOV: UInt16 = 0xB104
    public static let canonMP4: UInt16 = 0xB982
}
