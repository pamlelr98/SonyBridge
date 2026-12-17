#import "../macos/SonyHeadphonesClient-Bridging-Header.h"

#import "../macos/SonyHeadsetName.h"

void failNextControlAttempt(void);
void setConnectedHeadsets(NSArray<NSString *> * _Nonnull addresses);
void emitBluetoothChange(NSString * _Nonnull address, BOOL connected);
void dropControlLink(void);
int controlAttempts(void);
void setPlaybackSource(int source);
int audioStarts(void);
void failNextAudioStart(void);
void failNextSourceRead(void);
void failStreamingSession(NSString * _Nonnull address);
void simulateOutputChange(BOOL changed);
