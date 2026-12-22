// ObjCTry.h
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface ObjCTry : NSObject
+ (nullable NSException *)run:(NS_NOESCAPE void (^)(void))block;
@end
NS_ASSUME_NONNULL_END

