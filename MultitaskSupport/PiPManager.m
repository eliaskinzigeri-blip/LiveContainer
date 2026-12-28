//
//  PiPManager.m
//  LiveContainer
//
//  Created by s s on 2025/6/3.
//
#include "PiPManager.h"
#include "AppSceneViewController.h"
#include "DecoratedAppSceneViewController.h"
#include "../LiveContainer/utils.h"
#include <notify.h>

API_AVAILABLE(ios(16.0))
@interface PiPManager()
@property(nonatomic, strong) UIView *pipVideoCallContentView;
@property(nonatomic, strong) AVPictureInPictureVideoCallViewController *pipVideoCallViewController;
@property(nonatomic, strong) AVPictureInPictureController *pipController;
@property(nonatomic) AppSceneViewController* displayingVC;
// SideStore shell: true while a PiP started by iOS when leaving the app is showing
@property(nonatomic) BOOL scStartedAutomatically;
// SideStore shell: bumped on every video state change, to cancel a pending "video stopped"
@property(nonatomic) NSUInteger scVideoStateGeneration;
@end


@implementation PiPManager
API_AVAILABLE(ios(16.0))
static PiPManager* sharedInstance = nil;

+ (instancetype)shared {
    if(!sharedInstance)
        sharedInstance = [[self alloc] init];
    return sharedInstance;
}

- (DecoratedAppSceneViewController *)displayingDecoratedVC {
    return (id)self.displayingVC.delegate;
}

- (BOOL)isPiP {
    return self.pipController.isPictureInPictureActive;
}

- (BOOL)isPiPWithVC:(AppSceneViewController*)vc {
    return self.pipController.isPictureInPictureActive && self.displayingVC == vc;
}

- (BOOL)isPiPWithDecoratedVC:(UIViewController*)vc {
    return self.pipController.isPictureInPictureActive && self.displayingDecoratedVC == vc;
}

- (instancetype)init {
    NSError* error = nil;
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:&error];
    [[AVAudioSession sharedInstance] setActive:YES withOptions:1 error:&error];
    // SideStore shell: coming back to SideStore brings the app back from PiP to its full window
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scHostDidBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    // SideStore shell: the guest app says when it plays a video (TweakLoader, UIKit+GuestHooks.m)
    int token = 0;
    __weak PiPManager *weakSelf = self;
    notify_register_dispatch("io.sidestore.shell.video-state", &token, dispatch_get_main_queue(), ^(int t) {
        [weakSelf scRefreshAutoStart];
    });
    return self;
}

- (BOOL)scDisplayedAppPlaysVideo {
    NSString *dataUUID = self.displayingVC.dataUUID;
    if(!dataUUID) return NO;
    return [NSUserDefaults.lcSharedDefaults boolForKey:[@"SCVideoPlaying." stringByAppendingString:dataUUID]];
}

/// PiP starts by itself when leaving only while the app plays a video.
- (void)scRefreshAutoStart {
    if(!PiPManager.autoPiPEnabled || !self.pipController) return;
    NSUInteger generation = ++self.scVideoStateGeneration;
    if([self scDisplayedAppPlaysVideo]) {
        self.pipController.canStartPictureInPictureAutomaticallyFromInline = YES;
    } else {
        // a video paused because the user is leaving must still go to PiP: turn it off a little later
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if(generation != self.scVideoStateGeneration || self.pipController.isPictureInPictureActive) return;
            if(UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            self.pipController.canStartPictureInPictureAutomaticallyFromInline = NO;
        });
    }
}

+ (BOOL)autoPiPEnabled {
    if(![NSUserDefaults sideStoreExist]) return NO;
    id value = [NSUserDefaults.standardUserDefaults objectForKey:@"SCAutoPiP"];
    return value ? [value boolValue] : YES;
}

- (void)scHostDidBecomeActive {
    if(self.scStartedAutomatically && self.pipController.isPictureInPictureActive) {
        [self.pipController stopPictureInPicture];
    }
    self.scStartedAutomatically = NO;
}

/// Builds the PiP controller for `vc`, ready to be started by hand or by iOS.
- (void)setUpControllerWithVC:(AppSceneViewController*)vc {
    self.displayingVC = vc;
    self.pipVideoCallViewController = [AVPictureInPictureVideoCallViewController new];
    self.pipVideoCallViewController.preferredContentSize = vc.view.bounds.size;
    if(vc.usesHostingControllerAPI) {
        self.pipVideoCallContentView = [[UIView alloc] initWithFrame:self.pipVideoCallViewController.view.bounds];
        //self.pipVideoCallContentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.pipVideoCallContentView.layer.anchorPoint = CGPointMake(0, 0);
        self.pipVideoCallContentView.layer.position = CGPointMake(0, 0);
        [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
    } else {
        self.pipVideoCallContentView = vc.contentView;
    }
    AVPictureInPictureControllerContentSource* contentSource =  [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:vc.view contentViewController:self.pipVideoCallViewController];
    self.pipController = [[AVPictureInPictureController alloc] initWithContentSource:contentSource];
    // SideStore shell: with automatic PiP, only during a video (see scRefreshAutoStart)
    self.pipController.canStartPictureInPictureAutomaticallyFromInline = PiPManager.autoPiPEnabled ? [self scDisplayedAppPlaysVideo] : YES;
    self.pipController.delegate = self;
    [self.pipController setValue:@1 forKey:@"controlsStyle"];
}

// needs proper testing on device: relies on iOS starting a video-call PiP by itself when the host leaves
- (void)prepareAutoPiPWithVC:(AppSceneViewController*)vc {
    if(!PiPManager.autoPiPEnabled || !vc) return;
    if(self.pipController.isPictureInPictureActive) return;   // never take over a PiP that is showing
    if(self.displayingVC == vc && self.pipController) return;
    [self setUpControllerWithVC:vc];
}

- (void)startPiPWithVC:(AppSceneViewController*)vc {
    [self.pipController stopPictureInPicture];
    if(self.displayingVC) {
        [self.displayingDecoratedVC unminimizeWindowPiP];
        [self pictureInPictureControllerDidStopPictureInPicture:self.pipController];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([self.pipController isPictureInPictureActive] * 0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self setUpControllerWithVC:vc];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.pipController startPictureInPicture];
        });
    });

}

- (void)stopPiP {
    [self.pipController stopPictureInPicture];
}

// PIP delegate
- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    // started by iOS while SideStore goes to the background (not from the window menu)
    self.scStartedAutomatically = UIApplication.sharedApplication.applicationState != UIApplicationStateActive;
    [self.displayingDecoratedVC minimizeWindowPiP];
    if(self.displayingVC.usesHostingControllerAPI) {
        self.pipVideoCallContentView.frame = CGRectMake(0, 0, self.displayingVC.view.bounds.size.width, self.displayingVC.view.bounds.size.height);
        self.pipVideoCallViewController.additionalSafeAreaInsets = self.displayingVC.view.safeAreaInsets;
        [self.pipVideoCallContentView addSubview:self.displayingVC.contentView];
    } else {
        self.displayingVC.contentView.frame = CGRectMake(0, 0, self.displayingVC.view.bounds.size.width, self.displayingVC.view.bounds.size.height);
    }
    [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
    [self.pipVideoCallViewController.view.layer addObserver:self
                                forKeyPath:@"bounds"
                                   options:NSKeyValueObservingOptionNew
                                   context:NULL];
    self.pipVideoCallViewController.preferredContentSize = self.displayingVC.view.bounds.size;
    [self.displayingVC setBackgroundNotificationEnabled:false];
    self.displayingVC.shouldIgnoreSceneUpdates = YES;
}



- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    
}

- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    self.displayingVC.shouldIgnoreSceneUpdates = NO;
    [self.displayingDecoratedVC unminimizeWindowPiP];
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [self.displayingVC.view insertSubview:self.displayingVC.contentView atIndex:0];
    [self.displayingVC setBackgroundNotificationEnabled:true];
    // resize if needed (eg orientation differs)
    [self.displayingDecoratedVC updateVerticalConstraints];
    
    self.pipVideoCallContentView.transform = CGAffineTransformIdentity;
    if([NSUserDefaults.lcSharedDefaults boolForKey:@"LCAutoEndPiP"]) {
        self.pipController = nil;
        self.pipVideoCallViewController = nil;
        // SideStore shell: get ready again for the next time the user leaves the app
        AppSceneViewController *vc = self.displayingVC;
        if(PiPManager.autoPiPEnabled && vc) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self prepareAutoPiPWithVC:vc];
            });
        }
    }
    // FIXME: HostingController path causes a tiny flicker during transition to and from PiP.
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController failedToStartPictureInPictureWithError:(NSError *)error {
    NSLog(@"%@", error.description);
}

- (void)observeValueForKeyPath:(NSString*)keyPath ofObject:(NSObject*)object change:(NSDictionary<NSString *,id> *) change context:(void *) context {
    CGRect rect = [change[@"new"] CGRectValue];
    CGFloat scale = self.displayingVC.usesHostingControllerAPI ? self.displayingVC.scaleRatio : 1;
    CGAffineTransform transform1 = CGAffineTransformScale(CGAffineTransformIdentity, rect.size.width / self.displayingVC.contentView.bounds.size.width/scale,rect.size.height /self.displayingVC.contentView.bounds.size.height/scale);
    self.pipVideoCallContentView.transform = transform1;
}

@end
