//
//  PiPManager.h
//  LiveContainer
//
//  Created by s s on 2025/6/3.
//
@import Foundation;
@import AVKit;
@import UIKit;
#import "FoundationPrivate.h"
#import "AppSceneViewController.h"

API_AVAILABLE(ios(16.0))
@interface PiPManager : NSObject<AVPictureInPictureControllerDelegate>
@property (class, nonatomic, readonly) PiPManager *shared;
@property (nonatomic, readonly) bool isPiP;
- (BOOL)isPiPWithVC:(AppSceneViewController*)vc;
- (BOOL)isPiPWithDecoratedVC:(UIViewController*)vc;
- (void)stopPiP;
- (void)startPiPWithVC:(AppSceneViewController*)vc;
/// SideStore shell: gets PiP ready for `vc` without starting it, so iOS starts it by itself when
/// the user leaves the app (and it is stopped again when they come back).
- (void)prepareAutoPiPWithVC:(AppSceneViewController*)vc;
/// SideStore shell: whether apps go to PiP by themselves when leaving (SCAutoPiP, on by default).
@property (class, nonatomic, readonly) BOOL autoPiPEnabled;

@end
