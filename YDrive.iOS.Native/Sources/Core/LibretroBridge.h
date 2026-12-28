#ifndef LibretroBridge_h
#define LibretroBridge_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, YDriveEmulationCore) {
    YDriveEmulationCorePicoDrive NS_SWIFT_NAME(picoDrive) = 0,
    YDriveEmulationCoreYDCore    NS_SWIFT_NAME(ydCore)    = 1,
};

typedef NS_ENUM(NSInteger, YDrivePixelFormat) {
    YDrivePixelFormatTRGB1555 NS_SWIFT_NAME(trgb1555) = 0,
    YDrivePixelFormatXRGB8888 NS_SWIFT_NAME(xrgb8888) = 1,
    YDrivePixelFormatRGB565   NS_SWIFT_NAME(rgb565)   = 2,
};

typedef struct {
    const void * _Nullable data;     // may be NULL on dupe frame
    unsigned int           width;
    unsigned int           height;
    size_t                 pitch;
    YDrivePixelFormat      pixelFormat;
} YDriveVideoFrame;

typedef void (^YDriveVideoFrameCallback)(YDriveVideoFrame frame);
typedef void (^YDriveAudioPCMCallback)(const int16_t * _Nonnull data, size_t frames);

/// Thread safety: `loadGameAtPath:error:` and `unload` must be called from a single thread;
/// `runFrame` is called from the emulation background thread.
__attribute__((swift_attr("@Sendable")))
@interface YDriveLibretroBridge : NSObject

@property (nonatomic, assign) YDriveEmulationCore selectedCore;

/// Forwarded via RETRO_ENVIRONMENT_GET_VARIABLE.
@property (nonatomic, assign) BOOL fastMemoryEnabled;
@property (nonatomic, assign) BOOL audioInterpolationEnabled;
@property (nonatomic, assign) BOOL forceSixButtonPad;
@property (nonatomic, assign) BOOL segaCDExperimentalEnabled;

@property (atomic, assign) BOOL isPaused;
@property (nonatomic, readonly) BOOL isRunning;

@property (nonatomic, readonly) unsigned int videoWidth;
@property (nonatomic, readonly) unsigned int videoHeight;
@property (nonatomic, readonly) float        aspectRatio;
@property (nonatomic, readonly) double       targetFPS;
@property (nonatomic, readonly) double       audioSampleRate;
@property (nonatomic, readonly) YDrivePixelFormat currentPixelFormat;

@property (nonatomic, copy, nullable) YDriveVideoFrameCallback onVideoFrame;
@property (nonatomic, copy, nullable) YDriveAudioPCMCallback onAudioPCM;

/// TEMP diagnostics: called on the emulation thread the first time libretro's
/// per-frame input poll observes a freshly pressed button.
@property (nonatomic, copy, nullable) void (^onInputPolled)(unsigned buttonID, double latencyMs);

/// TEMP diagnostics: single-line traces (button lifecycle summaries, slow retro_run calls).
@property (nonatomic, copy, nullable) void (^onInputTrace)(NSString *message);

- (BOOL)loadGameAtPath:(NSString *)romPath error:(NSError **)error;
- (void)setButton:(unsigned)buttonID pressed:(BOOL)pressed;
- (void)runFrame;
- (void)unload;
- (void)reset;
- (NSData * _Nullable)saveState;
- (BOOL)loadState:(NSData *)data;

@end

/// TEMP diagnostics: video presentation correlation (see LibretroBridge.m).
FOUNDATION_EXPORT uint64_t YDriveCurrentFrameIndex(void);
FOUNDATION_EXPORT void YDriveNotePresented(uint64_t producedFrame, uint64_t presentedUptimeNs);

NS_ASSUME_NONNULL_END

#endif /* LibretroBridge_h */
