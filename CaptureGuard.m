#import "CaptureGuard.h"
NSString * _Nullable FFApplyMovieSettings(AVCaptureMovieFileOutput *output, NSDictionary<NSString *, id> * _Nullable settings, AVCaptureConnection *connection) {
    @try {
        [output setOutputSettings:settings forConnection:connection];
        return nil;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason ?: @"Configuração rejeitada"];
    }
}
