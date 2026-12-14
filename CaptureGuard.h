#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
// AVFoundation can raise NSException for rejected encoding dictionaries.
// Bridge the documented validation failure into a recoverable Swift error.
NSString * _Nullable FFApplyMovieSettings(AVCaptureMovieFileOutput *output, NSDictionary<NSString *, id> * _Nullable settings, AVCaptureConnection *connection);
NS_ASSUME_NONNULL_END
