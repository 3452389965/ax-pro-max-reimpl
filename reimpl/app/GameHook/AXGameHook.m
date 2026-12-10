// AXGameHook — 注入层。
//
// 被 LC_LOAD_DYLIB 注入到宿主 App（目标游戏）之后，在宿主进程内建一个
// 高于其全部窗口的透明 UIWindow，把悬浮球压在游戏画面之上。代码跑在
// 宿主进程里，因此不需要越狱、不需要私有 entitlement、也不需要内核读写；
// 代价是必须先对目标 IPA 做一次 Mach-O 注入 + 重签。

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <os/log.h>

static UIColor *AXAccentColor(void) {
    return [UIColor colorWithRed:0.35 green:0.78 blue:1.0 alpha:1.0];
}

static UILabel *AXMakeLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

@interface AXOverlayWindow : UIWindow
@end

/// 只有悬浮球 / 面板区域吃事件，其余点全部透传给宿主 App 自己的窗口。
@implementation AXOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == nil) {
        return nil;
    }
    if (hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}

@end

@interface AXHookController : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, assign) BOOL panelOpen;
@property (nonatomic, assign) CGPoint ballOrigin;
@end

@implementation AXHookController

+ (instancetype)shared {
    static AXHookController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[AXHookController alloc] init];
    });
    return shared;
}

- (UIWindowScene *)foregroundScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState == UISceneActivationStateForegroundActive) {
            return windowScene;
        }
        if (fallback == nil) {
            fallback = windowScene;
        }
    }
    return fallback;
}

- (void)installIfNeeded {
    if (self.window != nil) {
        return;
    }
    UIWindowScene *scene = [self foregroundScene];
    if (scene == nil) {
        os_log(OS_LOG_DEFAULT, "[AXGameHook] no window scene yet");
        return;
    }

    AXOverlayWindow *window = [[AXOverlayWindow alloc] initWithWindowScene:scene];
    window.windowLevel = UIWindowLevelAlert + 1000;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    window.hidden = NO;
    self.window = window;

    CGRect bounds = window.bounds;
    CGFloat ballSize = 54;
    self.ballOrigin = CGPointMake(bounds.size.width - ballSize - 14, bounds.size.height * 0.60);

    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(self.ballOrigin.x, self.ballOrigin.y, ballSize, ballSize)];
    ball.backgroundColor = [UIColor colorWithRed:0.08 green:0.11 blue:0.16 alpha:0.96];
    ball.layer.borderWidth = 1;
    ball.layer.borderColor = [AXAccentColor() colorWithAlphaComponent:0.65].CGColor;
    ball.layer.cornerRadius = ballSize / 2;
    ball.userInteractionEnabled = YES;
    UILabel *glyph = AXMakeLabel(@"AX", 16, UIFontWeightHeavy, AXAccentColor());
    glyph.textAlignment = NSTextAlignmentCenter;
    [ball addSubview:glyph];
    [NSLayoutConstraint activateConstraints:@[
        [glyph.centerXAnchor constraintEqualToAnchor:ball.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:ball.centerYAnchor]
    ]];
    [root.view addSubview:ball];
    self.ball = ball;

    [ball addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)]];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [ball addGestureRecognizer:pan];

    UIView *panel = [self buildPanel];
    panel.hidden = YES;
    [root.view addSubview:panel];
    self.panel = panel;

    [self layoutOverlay];

    os_log(OS_LOG_DEFAULT, "[AXGameHook] overlay installed level=%d bounds=%{public}@ pid=%d",
           (int)window.windowLevel, NSStringFromCGRect(bounds), getpid());
}

- (UIView *)buildPanel {
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 250, 286)];
    panel.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:0.97];
    panel.layer.cornerRadius = 18;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.12] CGColor];
    panel.layer.masksToBounds = YES;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:panel.topAnchor constant:16]
    ]];

    [stack addArrangedSubview:AXMakeLabel(@"AX Pro Max", 20, UIFontWeightHeavy, [UIColor whiteColor])];

    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    UILabel *subtitle = AXMakeLabel([NSString stringWithFormat:@"注入层 · %@", bundle],
                                    11, UIFontWeightRegular, [UIColor colorWithWhite:0.65 alpha:1]);
    subtitle.numberOfLines = 2;
    [stack addArrangedSubview:subtitle];

    [stack addArrangedSubview:AXMakeLabel(@"状态：已注入宿主进程", 12, UIFontWeightMedium, AXAccentColor())];
    [stack addArrangedSubview:AXMakeLabel(
        [NSString stringWithFormat:@"PID %d · 窗口层级 %d", getpid(), (int)(UIWindowLevelAlert + 1000)],
        12, UIFontWeightRegular, [UIColor colorWithWhite:0.78 alpha:1])];

    UILabel *hint = AXMakeLabel(@"悬浮球可拖动；点按展开/收起面板；面板外的触摸全部透传给游戏。",
                                11, UIFontWeightRegular, [UIColor colorWithWhite:0.55 alpha:1]);
    hint.numberOfLines = 0;
    [stack addArrangedSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"收起面板" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [close setTitleColor:AXAccentColor() forState:UIControlStateNormal];
    close.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    close.layer.cornerRadius = 10;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close.heightAnchor constraintEqualToConstant:36].active = YES;
    [close addTarget:self action:@selector(collapsePanel) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:close];

    return panel;
}

- (void)layoutOverlay {
    if (self.window == nil) {
        return;
    }
    CGRect bounds = self.window.bounds;
    CGFloat ballSize = 54;
    self.ball.frame = CGRectMake(self.ballOrigin.x, self.ballOrigin.y, ballSize, ballSize);
    self.panel.frame = CGRectMake(
        MAX(12, MIN(bounds.size.width - 250 - 12, self.ballOrigin.x - 186)),
        MAX(56, self.ballOrigin.y - 286 - 12),
        250, 286
    );
}

- (void)handleTap:(UITapGestureRecognizer *)tap {
    self.panelOpen = !self.panelOpen;
    self.panel.hidden = !self.panelOpen;
    [self layoutOverlay];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint delta = [pan translationInView:self.window];
    [pan setTranslation:CGPointZero inView:self.window];
    CGRect bounds = self.window.bounds;
    CGFloat ballSize = 54;
    self.ballOrigin = CGPointMake(
        MAX(6, MIN(bounds.size.width - ballSize - 6, self.ballOrigin.x + delta.x)),
        MAX(48, MIN(bounds.size.height - ballSize - 24, self.ballOrigin.y + delta.y))
    );
    [self layoutOverlay];
}

- (void)collapsePanel {
    self.panelOpen = NO;
    self.panel.hidden = YES;
}

@end

__attribute__((constructor))
static void AXGameHookInit(void) {
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    os_log(OS_LOG_DEFAULT, "[AXGameHook] dylib loaded pid=%d bundle=%{public}@", getpid(), bundle);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            [[AXHookController shared] installIfNeeded];
        }];
        [[AXHookController shared] installIfNeeded];
    });
}
