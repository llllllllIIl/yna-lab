#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AVAudioEngine reports some errors as Objective-C exceptions, which Swift cannot catch.
/// Returns the exception raised by the block, or nil.
NSException * _Nullable ObjCTry(void (NS_NOESCAPE ^block)(void));

NS_ASSUME_NONNULL_END
