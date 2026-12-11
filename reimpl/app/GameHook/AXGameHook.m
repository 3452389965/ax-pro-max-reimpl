// AXGameHook — 注入层（宿主进程内悬浮球）。
//
// 被 LC_LOAD_DYLIB 注入到宿主 App 之后，在宿主进程里建一个高于其全部窗口的
// 透明 UIWindow，把悬浮球压在宿主画面上。代码跑在宿主进程内，不需要越狱、
// 不需要私有 entitlement、也不需要内核读写；代价是必须先对目标 IPA 做一次
// Mach-O 注入 + 重签。
//
// 这一版专治游戏场景：
//   1. 旋转 / 分屏 / 场景重建都会重新布局，球不会跑出屏幕
//   2. 球的位置按归一化坐标存 NSUserDefaults，杀进程再开还在原处
//   3. 宿主换 scene（如游戏内嵌 WebView 场景切换）会重建覆盖窗
//   4. 面板按横屏/竖屏自适应，永不出界
//   5. 除球与面板外，所有触摸原样透传给游戏

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <os/log.h>

static NSString *const kAXBallCenterX = @"ax.hook.ball.cx";   // 0..1 归一化
static NSString *const kAXBallCenterY = @"ax.hook.ball.cy";
static NSString *const kAXBallSizeKey = @"ax.hook.ball.size";
static NSString *const kAXBallAlphaKey = @"ax.hook.ball.alpha";

static os_log_t AXLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.axpro.reimpl.gamehook", "overlay");
    });
    return log;
}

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

#pragma mark - 覆盖窗

@interface AXOverlayWindow : UIWindow
@property (nonatomic, copy) void (^onLayout)(void);
@end

@implementation AXOverlayWindow

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.onLayout) {
        self.onLayout();
    }
}

/// 只有球 / 面板吃事件，其余点全部透传给宿主。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == nil || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}

@end

#pragma mark - 控制器

@interface AXHookController : NSObject
@property (nonatomic, strong) AXOverlayWindow *window;
@property (nonatomic, strong) UIView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, assign) BOOL panelOpen;
@property (nonatomic, assign) CGPoint ballCenter;   // 归一化 0..1
@property (nonatomic, assign) CGFloat ballSize;
@property (nonatomic, assign) CGFloat ballAlpha;
@property (nonatomic, assign) BOOL installed;
@property (nonatomic, assign) BOOL layingOut;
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

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        CGFloat size = [defaults doubleForKey:kAXBallSizeKey];
        CGFloat alpha = [defaults doubleForKey:kAXBallAlphaKey];
        _ballSize = (size >= 36 && size <= 120) ? size : 54;
        _ballAlpha = (alpha >= 0.2 && alpha <= 1.0) ? alpha : 0.96;
        _ballCenter = CGPointMake(-1, -1);   // <0 表示没存过，用默认位置

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(sceneChanged:)
                       name:UIWindowSceneDidActivateNotification object:nil];
        [center addObserver:self selector:@selector(sceneChanged:)
                       name:UIWindowSceneDidDisconnectNotification object:nil];
        [center addObserver:self selector:@selector(appBecameActive:)
                       name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(orientationChanged:)
                       name:UIDeviceOrientationDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark 场景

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

- (BOOL)windowIsUsable {
    if (self.window == nil) {
        return NO;
    }
    UIWindowScene *scene = self.window.windowScene;
    if (scene == nil) {
        return NO;
    }
    return scene.activationState != UISceneActivationStateUnattached;
}

- (void)sceneChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self windowIsUsable]) {
            os_log(AXLog(), "[AXGameHook] scene changed, rebuilding overlay");
            [self teardown];
        }
        [self installIfNeeded];
    });
}

- (void)appBecameActive:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self installIfNeeded];
        [self relayout];
    });
}

- (void)orientationChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self relayout];
    });
}

#pragma mark 安装

- (void)installIfNeeded {
    if ([self windowIsUsable]) {
        [self relayout];
        return;
    }
    [self teardown];

    UIWindowScene *scene = [self foregroundScene];
    if (scene == nil) {
        os_log(AXLog(), "[AXGameHook] no window scene yet, will retry");
        return;
    }

    AXOverlayWindow *window = [[AXOverlayWindow alloc] initWithWindowScene:scene];
    window.windowLevel = UIWindowLevelAlert + 1000;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;

    __weak typeof(self) weakSelf = self;
    window.onLayout = ^{
        [weakSelf relayout];
    };

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    window.hidden = NO;
    self.window = window;

    UIView *ball = [[UIView alloc] initWithFrame:CGRectZero];
    ball.backgroundColor = [UIColor colorWithRed:0.08 green:0.11 blue:0.16 alpha:self.ballAlpha];
    ball.layer.borderWidth = 1;
    ball.layer.borderColor = [AXAccentColor() colorWithAlphaComponent:0.65].CGColor;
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

    [ball addGestureRecognizer:[[UITapGestureRecognizer alloc]
                                initWithTarget:self action:@selector(handleTap:)]];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                    initWithTarget:self action:@selector(handlePan:)];
    [ball addGestureRecognizer:pan];

    UIView *panel = [self buildPanel];
    panel.hidden = YES;
    [root.view addSubview:panel];
    self.panel = panel;

    self.installed = YES;
    [self relayout];

    os_log(AXLog(), "[AXGameHook] overlay installed level=%d pid=%d bundle=%{public}@",
           (int)window.windowLevel, getpid(),
           [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown");
}

- (void)teardown {
    if (self.window == nil) {
        return;
    }
    [self.window removeFromSuperview];
    self.window.hidden = YES;
    self.window = nil;
    self.ball = nil;
    self.panel = nil;
    self.installed = NO;
    os_log(AXLog(), "[AXGameHook] overlay torn down");
}

#pragma mark 布局

- (CGRect)usableBounds {
    CGRect bounds = self.window.bounds;
    UIEdgeInsets insets = self.window.safeAreaInsets;
    return CGRectMake(insets.left, insets.top,
                      bounds.size.width - insets.left - insets.right,
                      bounds.size.height - insets.top - insets.bottom);
}

- (void)relayout {
    if (self.layingOut) {
        return;
    }
    if (self.window == nil || self.ball == nil) {
        return;
    }
    self.layingOut = YES;
    @try {
    CGRect bounds = self.window.bounds;
    if (bounds.size.width < 1 || bounds.size.height < 1) {
        return;
    }
    UIEdgeInsets insets = self.window.safeAreaInsets;
    CGFloat size = self.ballSize;
    CGFloat half = size / 2.0;

    if (self.ballCenter.x < 0 || self.ballCenter.y < 0) {
        self.ballCenter = CGPointMake(1.0 - (half + 10) / bounds.size.width, 0.60);
    }

    CGFloat minX = insets.left + half + 2;
    CGFloat maxX = bounds.size.width - insets.right - half - 2;
    CGFloat minY = insets.top + half + 2;
    CGFloat maxY = bounds.size.height - insets.bottom - half - 2;
    if (maxX < minX) { maxX = minX; }
    if (maxY < minY) { maxY = minY; }

    CGFloat cx = self.ballCenter.x * bounds.size.width;
    CGFloat cy = self.ballCenter.y * bounds.size.height;
    cx = MAX(minX, MIN(maxX, cx));
    cy = MAX(minY, MIN(maxY, cy));
    self.ballCenter = CGPointMake(cx / bounds.size.width, cy / bounds.size.height);

    self.ball.frame = CGRectMake(cx - half, cy - half, size, size);
    self.ball.layer.cornerRadius = half;
    self.ball.alpha = self.ballAlpha;

    CGFloat availW = bounds.size.width - insets.left - insets.right - 24;
    CGFloat availH = bounds.size.height - insets.top - insets.bottom - 24;
    CGSize panelSize = CGSizeMake(MAX(160, MIN(300, availW)), MAX(140, MIN(300, availH)));
    CGFloat px = cx - panelSize.width - 14;
    if (px < insets.left + 8) {
        px = cx + 14;
    }
    px = MAX(insets.left + 8, MIN(bounds.size.width - insets.right - panelSize.width - 8, px));
    CGFloat py = cy - panelSize.height / 2;
    py = MAX(insets.top + 8, MIN(bounds.size.height - insets.bottom - panelSize.height - 8, py));
    self.panel.frame = CGRectMake(px, py, panelSize.width, panelSize.height);
    } @finally {
        self.layingOut = NO;
    }
}

#pragma mark 面板

- (UIView *)buildPanel {
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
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
        [stack.topAnchor constraintEqualToAnchor:panel.topAnchor constant:16],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:panel.bottomAnchor constant:-16]
    ]];

    [stack addArrangedSubview:AXMakeLabel(@"AX Pro Max", 20, UIFontWeightHeavy, [UIColor whiteColor])];

    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    UILabel *subtitle = AXMakeLabel([NSString stringWithFormat:@"注入层 · %@", bundle],
                                    11, UIFontWeightRegular, [UIColor colorWithWhite:0.65 alpha:1]);
    subtitle.numberOfLines = 2;
    [stack addArrangedSubview:subtitle];

    [stack addArrangedSubview:AXMakeLabel(@"状态：已注入宿主进程", 12, UIFontWeightMedium, AXAccentColor())];
    [stack addArrangedSubview:AXMakeLabel(
        [NSString stringWithFormat:@"PID %d · 层级 %d", getpid(), (int)(UIWindowLevelAlert + 1000)],
        12, UIFontWeightRegular, [UIColor colorWithWhite:0.78 alpha:1])];

    UILabel *hint = AXMakeLabel(@"球可拖动；点按展开/收起；面板外触摸全部透传给游戏。",
                                11, UIFontWeightRegular, [UIColor colorWithWhite:0.55 alpha:1]);
    hint.numberOfLines = 0;
    [stack addArrangedSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"收起面板" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [close setTitleColor:AXAccentColor() forState:UIControlStateNormal];
    close.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    close.layer.cornerRadius = 10;
    [close.heightAnchor constraintEqualToConstant:36].active = YES;
    [close addTarget:self action:@selector(collapsePanel) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:close];

    return panel;
}

#pragma mark 手势

- (void)handleTap:(UITapGestureRecognizer *)tap {
    self.panelOpen = !self.panelOpen;
    self.panel.hidden = !self.panelOpen;
    [self relayout];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (self.window == nil) {
        return;
    }
    CGPoint delta = [pan translationInView:self.window];
    [pan setTranslation:CGPointZero inView:self.window];
    CGSize size = self.window.bounds.size;
    if (size.width < 1 || size.height < 1) {
        return;
    }
    self.ballCenter = CGPointMake((self.ballCenter.x * size.width + delta.x) / size.width,
                                  (self.ballCenter.y * size.height + delta.y) / size.height);
    [self relayout];

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults setDouble:self.ballCenter.x forKey:kAXBallCenterX];
        [defaults setDouble:self.ballCenter.y forKey:kAXBallCenterY];
        [defaults synchronize];
        os_log(AXLog(), "[AXGameHook] ball moved to %.3f,%.3f", self.ballCenter.x, self.ballCenter.y);
    }
}

- (void)collapsePanel {
    self.panelOpen = NO;
    self.panel.hidden = YES;
}

@end

#pragma mark - 入口

__attribute__((constructor))
static void AXGameHookInit(void) {
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    os_log(AXLog(), "[AXGameHook] dylib loaded pid=%d bundle=%{public}@", getpid(), bundle);

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    double cx = [defaults doubleForKey:kAXBallCenterX];
    double cy = [defaults doubleForKey:kAXBallCenterY];
    if (cx > 0 && cx <= 1 && cy > 0 && cy <= 1) {
        [AXHookController shared].ballCenter = CGPointMake(cx, cy);
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [[AXHookController shared] installIfNeeded];
    });
}
