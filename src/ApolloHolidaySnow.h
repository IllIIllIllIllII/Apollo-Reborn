#import <UIKit/UIKit.h>

// Holiday Snow: snowfall over the app and a snow cap on the tab bar.
// See ApolloHolidaySnow.xm.

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const ApolloHolidaySnowChangedNotification;

// Save the setting and add or remove that snow everywhere.
void ApolloHolidaySnowSetSnowfallEnabled(BOOL enabled);
void ApolloHolidaySnowSetCapEnabled(BOOL enabled);

// Caps a tweak-drawn glass button that sits on the Duo's floating rail (the
// profile's ••• and Accounts), or removes the cap when the setting is off.
// Idempotent; call it from layout.
void ApolloHolidaySnowSyncRailButton(UIView *button);

#ifdef __cplusplus
}
#endif
