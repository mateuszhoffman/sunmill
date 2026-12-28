// Declarations for undocumented CoreGraphics classes. The names are Apple's, as also listed in Chromium's virtual_display_util_mac.mm.
// Nothing here is linked by name in Swift without a runtime check: see PrivateAPI.swift.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// A virtual screen, or nil when this macOS no longer has the classes or refuses the request.
/// Keep the returned object alive: the screen disappears with it.
@interface SunVirtualScreen : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
+ (BOOL)isSupported;
+ (nullable instancetype)screenNamed:(NSString *)name
                                width:(uint32_t)width
                               height:(uint32_t)height
                                sharp:(BOOL)sharp
                              refresh:(double)refresh
                           millimeters:(CGSize)millimeters
                              product:(uint32_t)product
                               serial:(uint32_t)serial;
@end
extern const uint32_t SunVirtualVendor;

/// Things System Settings can do, reached the way System Settings reaches them. Everything answers "no" when a class is gone.
@interface SunSystem : NSObject
+ (BOOL)nightShiftSupported;
+ (BOOL)nightShiftOn;
+ (void)setNightShift:(BOOL)on;
+ (float)nightShiftStrength;
+ (void)setNightShiftStrength:(float)strength;
+ (BOOL)trueToneAvailable;
+ (BOOL)trueToneOn;
+ (void)setTrueTone:(BOOL)on;
+ (BOOL)canTuneDisplays;
+ (BOOL)hasHDR:(CGDirectDisplayID)display;
+ (BOOL)hdrOn:(CGDirectDisplayID)display;
+ (void)setHDR:(CGDirectDisplayID)display on:(BOOL)on;
+ (NSArray<NSString *> *)presets:(CGDirectDisplayID)display;
+ (NSInteger)activePreset:(CGDirectDisplayID)display;
+ (BOOL)setPreset:(CGDirectDisplayID)display index:(NSInteger)index;
+ (BOOL)canListColorModes;
/// Each has index, color, hdr, bits, current: the formats offered at the size and rate in use.
+ (NSArray<NSDictionary<NSString *, id> *> *)colorModes:(CGDirectDisplayID)display;
+ (BOOL)setColorMode:(CGDirectDisplayID)display index:(NSInteger)index;
@end
NS_ASSUME_NONNULL_END
