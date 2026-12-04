#import "UI/CLLyricsFullScreenView.h"
#import "UI/CLLayoutGeometry.h"
#import "UI/CLLyricsStyle.h"
#import "UI/CLSongMarquee.h"
#import "Util/CLPrefs.h"

#import <objc/message.h>

// Every measure of this view is in UI/CLLayoutGeometry.h (CLLayoutFullScreen*), shared with the
// settings preview. Only the button metrics below are this view's own.
static const CGFloat kCLFullScreenRowHeight = CLLayoutFullScreenRowHeight;
static const CGFloat kCLFullScreenRowLeading = CLLayoutFullScreenRowLeading;
static const CGFloat kCLFullScreenRowTrailing = CLLayoutFullScreenRowTrailing;
static const CGFloat kCLFullScreenProgressHeight = CLLayoutFullScreenProgressHeight;
static const CGFloat kCLFullScreenProgressBarThickness = CLLayoutFullScreenProgressThickness;
/// Keep the same touch-target width as the host while centring all three controls.
static const CGFloat kCLFullScreenTransportExtraWidth = 20.0;
/// The progress line's time labels and their gap to the bar.
static const CGFloat kCLFullScreenTimeWidth = 40.0;
static const CGFloat kCLFullScreenTimeGap = 8.0;
static const NSTimeInterval kCLFullScreenProgressTick = 0.5;
static NSString *const kCLLastSongDetailsCollapsed = @"lyricsLastCollapsed";

@interface CLLyricsTransportStack : UIStackView
@property (nonatomic) CGFloat verticalHitExpansion;
@end

@implementation CLLyricsTransportStack
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, 0.0, -_verticalHitExpansion), point);
}
@end

@implementation CLLyricsFullScreenView {
    CLLyricsPanelView *_panelView;
    UIView *_lyricsDivider;
    UILabel *_statusLabel;
    UILabel *_titleLabel;
    UILabel *_artistLabel;
    UIView *_songSeparatorView;
    UIButton *_songDetailsToggleButton;
    BOOL _songDetailsCollapsed;
    NSLayoutConstraint *_progressToSongConstraint;
    NSLayoutConstraint *_progressToFooterConstraint;
    // Expanded/narrow uses stacked controls and timeline; wide collapsed
    // switches to 50/50 inline timeline-left, controls-right constraints.
    NSLayoutConstraint *_progressExpandedLeadingConstraint;
    NSLayoutConstraint *_progressExpandedTrailingConstraint;
    NSLayoutConstraint *_progressInlineLeadingConstraint;
    NSLayoutConstraint *_progressInlineTrailingConstraint;
    NSLayoutConstraint *_progressInlineCenterYConstraint;
    NSLayoutConstraint *_transportInlineBottomConstraint;
    NSLayoutConstraint *_nowPlayingInlineTrailingConstraint;
    NSLayoutConstraint *_songDetailsToggleTrailingConstraint;
    // The disclosure follows the playback row normally, but becomes a
    // dedicated low restore target when controls auto-hide.
    NSLayoutConstraint *_songDetailsToggleNormalCenterConstraint;
    NSLayoutConstraint *_songDetailsToggleHiddenBottomConstraint;
    BOOL _inlineFooterActive;
    CLSongMarquee *_titleMarquee;
    CLSongMarquee *_artistMarquee;
    UIButton *_previousButton;
    UIButton *_playButton;
    UIButton *_nextButton;
    UIButton *_nowPlayingButton;
    UIView *_nowPlayingSeparator;
    BOOL _playing;
    /// YES once the host's own play/pause image was handed over; -setPlaying: then stays out of it.
    BOOL _hasHostPlayImage;
    CGFloat _buttonHeight;
    NSArray<NSLayoutConstraint *> *_transportSizeConstraints;
    CLLyricsTransportStack *_transportStack;
    NSLayoutConstraint *_transportRowHeightConstraint;
    UIStackView *_textStack;
    UIStackView *_playModeStack;
    NSArray<UIButton *> *_sourcePlayModeButtons;  // host owns its real controls
    NSMutableArray<UIButton *> *_mirrorPlayModeButtons;
    CGFloat _hostPlayModeWidth;
    NSLayoutConstraint *_playModeWidthConstraint;
    NSLayoutConstraint *_playModeBottomConstraint;
    NSLayoutConstraint *_nowPlayingWidthConstraint;
    NSLayoutConstraint *_transportWidthConstraint;
    NSLayoutConstraint *_transportLeadingCenterConstraint;
    NSLayoutConstraint *_transportToSeparatorConstraint;
    NSLayoutConstraint *_separatorToNowPlayingConstraint;
    NSLayoutConstraint *_progressBelowTransportConstraint;
    NSLayoutConstraint *_lyricsBelowSongConstraint;
    NSLayoutConstraint *_lyricsWhenControlsHiddenConstraint;
    NSTimer *_controlHideTimer;
    UITapGestureRecognizer *_revealControlsTap;
    BOOL _controlsAutoHidden;
    BOOL _hasCachedFooterMetrics;
    CGFloat _cachedFooterWidth, _cachedFooterHeight, _cachedButtonHeight;
    BOOL _cachedCollapsedState;
    // Progress (display only).
    UIView *_progressRow;
    UIView *_progressTrack;
    UIView *_progressFill;
    UILabel *_elapsedLabel;
    UILabel *_remainingLabel;
    CLPlaybackState *_playbackState;
    CGFloat _progressFraction;
    NSTimer *_progressTimer;
    BOOL _progressHiddenByPreference;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) [self cl_build];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) [self cl_build];
    return self;
}

- (CLLyricsPanelView *)panelView {
    return _panelView;
}

- (UIView *)lyricsDividerView {
    return _lyricsDivider;
}

- (UIView *)transportDividerView {
    return _nowPlayingSeparator;
}

- (NSArray<UIButton *> *)controlButtons {
    return @[ _previousButton, _playButton, _nextButton ];
}

- (NSArray<UIButton *> *)playModeButtons {
    return @[]; // Compact lyric view has no play-mode row
}

- (UIButton *)nowPlayingButton {
    return _nowPlayingButton;
}

- (UIButton *)songDetailsToggleButton {
    return _songDetailsToggleButton;
}

- (BOOL)isSongDetailsCollapsed {
    return _songDetailsCollapsed;
}

- (BOOL)arePlaybackControlsAutoHidden { return _controlsAutoHidden; }

#pragma mark - Building

UIButton *CLMakeHostStyleButton(BOOL prefersWhite) {
    Class modern = NSClassFromString(@"CPUIModernButton");
    UIButton *button = nil;
    if (modern && [modern isSubclassOfClass:UIButton.class]) {
        // -[CPUIPlayModeControlView initWithFrame:] / -[CPUITransportControlView initWithFrame:]
        // (iOS 17.3): +buttonWithType:0, an image, and for the transport row prefersWhite.
        button = [modern buttonWithType:UIButtonTypeCustom];
        SEL white = NSSelectorFromString(@"setPrefersWhiteInDefaultState:");
        if (prefersWhite && [button respondsToSelector:white]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(button, white, YES);
        }
    }
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tintColor = UIColor.labelColor;
    }
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.contentMode = UIViewContentModeCenter;
    button.imageView.contentMode = UIViewContentModeCenter;
    return button;
}

/// Equal strings, or both empty/nil.
static BOOL CLSameText(NSString *a, NSString *b) {
    if (a.length == 0 && b.length == 0) return YES;
    return [a isEqualToString:b];
}

static UIImage *CLSymbol(NSString *name, CGFloat pointSize, UIImageSymbolWeight weight) {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:weight];
    return [[UIImage systemImageNamed:name withConfiguration:configuration] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// One appearance-aware rule colour shared by all three iCarLy separators.
static UIColor *CLFullScreenDividerColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return [UIColor colorWithWhite:CLLayoutFullScreenLyricsDividerGrayForDarkMode(dark)
                                alpha:CLLayoutFullScreenLyricsDividerAlpha];
    }];
}

- (UIButton *)cl_transportButtonWithSymbol:(NSString *)symbol label:(NSString *)label {
    UIButton *button = CLMakeHostStyleButton(YES);
    [button setImage:CLSymbol(symbol, 22.0, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
    button.accessibilityLabel = label;
    [button addTarget:self action:@selector(cl_transportTouchDown:) forControlEvents:UIControlEventTouchDown];
    [button addTarget:self action:@selector(cl_transportTouchUp:)
     forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return button;
}

- (void)cl_build {
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    _revealControlsTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cl_revealControlsFromTap:)];
    _revealControlsTap.enabled = NO;
    _revealControlsTap.cancelsTouchesInView = YES;
    [self addGestureRecognizer:_revealControlsTap];

    _panelView = [[CLLyricsPanelView alloc] initWithFrame:CGRectZero];
    _panelView.translatesAutoresizingMaskIntoConstraints = NO;
    _panelView.fit = CLLayoutPanelFitRows;
    _panelView.hidden = YES;
    [self addSubview:_panelView];

    // Single, appearance-adaptive hairline exactly where lyrics fade out.
    // A dynamic UIColor follows CarPlay's light/dark trait changes automatically.
    // Anchoring to the viewport keeps it in place in every footer layout.
    _lyricsDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _lyricsDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _lyricsDivider.backgroundColor = CLFullScreenDividerColor();
    _lyricsDivider.userInteractionEnabled = NO;
    _lyricsDivider.hidden = YES;
    [self addSubview:_lyricsDivider];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel.userInteractionEnabled = NO;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 2;
    _statusLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold];
    _statusLabel.textColor = UIColor.secondaryLabelColor;
    _statusLabel.hidden = YES;
    [self addSubview:_statusLabel];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _artistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _artistLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _artistLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    _artistLabel.textColor = UIColor.secondaryLabelColor;
    _artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _artistLabel.textAlignment = NSTextAlignmentCenter;
    // Separate title/artist labels preserve their independent marquees; the
    // 1pt rule replaces the font-dependent Unicode divider.
    _songSeparatorView = [[UIView alloc] initWithFrame:CGRectZero];
    _songSeparatorView.translatesAutoresizingMaskIntoConstraints = NO;
    _songSeparatorView.backgroundColor = CLFullScreenDividerColor();
    _songSeparatorView.userInteractionEnabled = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_songSeparatorView.widthAnchor constraintEqualToConstant:CLLayoutFullScreenLyricsDividerThickness],
        [_songSeparatorView.heightAnchor constraintEqualToConstant:CLLayoutFullScreenSongSeparatorHeight],
    ]];
    [_songSeparatorView setContentHuggingPriority:UILayoutPriorityRequired
                                         forAxis:UILayoutConstraintAxisHorizontal];
    [_songSeparatorView setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                        forAxis:UILayoutConstraintAxisHorizontal];
    [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                 forAxis:UILayoutConstraintAxisHorizontal];
    [_artistLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                  forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:
        @[ _titleLabel, _songSeparatorView, _artistLabel ]];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    text.axis = UILayoutConstraintAxisHorizontal;
    text.alignment = UIStackViewAlignmentCenter;
    text.distribution = UIStackViewDistributionFillProportionally;
    text.spacing = 5.0;
    text.userInteractionEnabled = YES;
    // Tapping the title/artist line hides it; the separate chevron remains
    // available to restore the information without obscuring lyrics.
    UITapGestureRecognizer *detailsTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(cl_toggleSongDetails:)];
    [text addGestureRecognizer:detailsTap];
    text.clipsToBounds = YES; // Clip all overflowing marquee graphics to this row
    [text setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:text];
    _textStack = text;
    _titleMarquee = [CLSongMarquee new];
    _titleMarquee.role = @"full-screen title";
    _artistMarquee = [CLSongMarquee new];
    _artistMarquee.role = @"full-screen artist";
    [self cl_buildProgressRow];

    // The transport row: CarPlay's own button class, glyphs and height (the host's images replace
    // these fallbacks as soon as the customizer hands them over).
    _previousButton = [self cl_transportButtonWithSymbol:@"backward.fill" label:@"Previous"];
    _playButton = [self cl_transportButtonWithSymbol:@"play.fill" label:@"Play"];
    _nextButton = [self cl_transportButtonWithSymbol:@"forward.fill" label:@"Next"];
    _buttonHeight = CLLayoutHostTransportSmall;
    NSMutableArray<NSLayoutConstraint *> *sizes = [NSMutableArray array];
    for (UIButton *button in @[ _previousButton, _playButton, _nextButton ]) {
        NSLayoutConstraint *width = [button.widthAnchor constraintEqualToConstant:_buttonHeight + kCLFullScreenTransportExtraWidth];
        NSLayoutConstraint *height = [button.heightAnchor constraintEqualToConstant:_buttonHeight];
        [sizes addObjectsFromArray:@[ width, height ]];
    }
    // Freeze this list before microphone size constraints are appended: a host
    // buttonHeight refresh must NEVER resize the 44 x 26 play-mode microphone.
    _transportSizeConstraints = [sizes copy];

    // Navigation belongs to CarPlay's original top-left back button. Leave its
    // UINavigationController action untouched and use the dedicated return icon
    // to reveal native Now Playing without a navigation transition.

    // Centre all four controls as a single group (including the divider).
    // The smaller song/artist labels have their own row below the timeline.
    CLLyricsTransportStack *buttons = [[CLLyricsTransportStack alloc]
        initWithArrangedSubviews:@[ _previousButton, _playButton, _nextButton ]];
    _transportStack = buttons;
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    buttons.axis = UILayoutConstraintAxisHorizontal;
    buttons.alignment = UIStackViewAlignmentCenter;
    buttons.distribution = UIStackViewDistributionEqualSpacing;
    [self addSubview:buttons];
    [NSLayoutConstraint activateConstraints:_transportSizeConstraints];

    _nowPlayingButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _nowPlayingButton.translatesAutoresizingMaskIntoConstraints = NO;
    // Visual treatment only: no pill, circle or border. Keep a full-size
    // invisible 44 x 44pt touch/focus target for the smaller waveform glyph.
    _nowPlayingButton.backgroundColor = UIColor.clearColor;
    _nowPlayingButton.layer.cornerRadius = 0.0;
    _nowPlayingButton.layer.borderWidth = 0.0;
    _nowPlayingButton.clipsToBounds = NO;
    UIImage *waveform = CLSymbol(@"waveform", 12.5, UIImageSymbolWeightMedium);
    UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
    configuration.image = waveform ?: CLSymbol(@"music.note", 12.5, UIImageSymbolWeightMedium);
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
    configuration.baseForegroundColor = UIColor.labelColor;
    _nowPlayingButton.configuration = configuration;
    _nowPlayingButton.accessibilityLabel = @"Return to Now Playing";
    _nowPlayingButton.accessibilityHint = @"Closes lyrics and returns to the music player";
    // Match the native transport icons: dim only while the user holds the
    // waveform, and restore on release, cancellation or dragging away.
    [_nowPlayingButton addTarget:self action:@selector(cl_nowPlayingTouchDown:)
               forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [_nowPlayingButton addTarget:self action:@selector(cl_nowPlayingTouchUp:)
               forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                                UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [_nowPlayingButton addTarget:self action:@selector(cl_nowPlayingTapped:)
               forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_nowPlayingButton];

    _nowPlayingSeparator = [[UIView alloc] initWithFrame:CGRectZero];
    _nowPlayingSeparator.translatesAutoresizingMaskIntoConstraints = NO;
    _nowPlayingSeparator.backgroundColor = CLFullScreenDividerColor();
    _nowPlayingSeparator.userInteractionEnabled = NO;
    [self addSubview:_nowPlayingSeparator];

    // Dedicated disclosure in the free space at the far right of the
    // transport row. It never occupies an extra vertical row, so collapsing
    // metadata gives the saved space directly back to the lyrics panel.
    _songDetailsToggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _songDetailsToggleButton.translatesAutoresizingMaskIntoConstraints = NO;
    _songDetailsToggleButton.backgroundColor = UIColor.clearColor;
    _songDetailsToggleButton.accessibilityLabel = @"Hide song details";
    _songDetailsToggleButton.accessibilityHint = @"More room for lyrics";
    UIButtonConfiguration *detailsConfiguration = [UIButtonConfiguration plainButtonConfiguration];
    detailsConfiguration.image = CLSymbol(@"chevron.down", 12.0, UIImageSymbolWeightMedium);
    detailsConfiguration.baseForegroundColor = UIColor.secondaryLabelColor;
    detailsConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
    _songDetailsToggleButton.configuration = detailsConfiguration;
    [_songDetailsToggleButton addTarget:self action:@selector(cl_toggleSongDetails:)
                       forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_songDetailsToggleButton];

    _mirrorPlayModeButtons = [NSMutableArray array];
    _sourcePlayModeButtons = @[];
    _playModeStack = nil;
    _hostPlayModeWidth = 0.0;

    _nowPlayingWidthConstraint = [_nowPlayingButton.widthAnchor
        constraintEqualToConstant:CLLayoutFullScreenNowPlayingWidth];
    _transportWidthConstraint = [buttons.widthAnchor
        constraintEqualToConstant:CLLayoutFullScreenTransportMaxWidth];
    _transportRowHeightConstraint = [buttons.heightAnchor
        constraintEqualToConstant:kCLFullScreenRowHeight];
    // Leading edge is offset by half the combined transport/divider/return
    // width, so the whole group stays centred as displays change size.
    _transportLeadingCenterConstraint = [buttons.leadingAnchor
        constraintEqualToAnchor:self.centerXAnchor];
    _transportToSeparatorConstraint = [buttons.trailingAnchor
        constraintEqualToAnchor:_nowPlayingSeparator.leadingAnchor constant:-CLLayoutFullScreenFooterGap];
    _separatorToNowPlayingConstraint = [_nowPlayingSeparator.trailingAnchor
        constraintEqualToAnchor:_nowPlayingButton.leadingAnchor constant:-CLLayoutFullScreenFooterGap];

    _progressBelowTransportConstraint = [buttons.bottomAnchor constraintEqualToAnchor:_progressRow.topAnchor];
    _lyricsBelowSongConstraint = [_panelView.bottomAnchor constraintEqualToAnchor:buttons.topAnchor];
    _lyricsWhenControlsHiddenConstraint = [_panelView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-CLLayoutFullScreenFooterBottom];
    // Expanded: timeline sits above song metadata. Collapsed: timeline drops
    // to the same footer baseline, recovering the 18pt row and 5pt gap.
    _progressToSongConstraint = [_progressRow.bottomAnchor
        constraintEqualToAnchor:text.topAnchor constant:-CLLayoutFullScreenProgressToSongGap];
    _progressToFooterConstraint = [_progressRow.bottomAnchor
        constraintEqualToAnchor:self.bottomAnchor constant:-CLLayoutFullScreenFooterBottom];

    _progressExpandedLeadingConstraint = [_progressRow.leadingAnchor
        constraintEqualToAnchor:self.leadingAnchor constant:kCLFullScreenRowLeading];
    _progressExpandedTrailingConstraint = [self.trailingAnchor
        constraintEqualToAnchor:_progressRow.trailingAnchor constant:kCLFullScreenRowTrailing];
    _progressInlineLeadingConstraint = [_progressRow.leadingAnchor
        constraintEqualToAnchor:self.leadingAnchor constant:CLLayoutFullScreenInlineLeftInset];
    _progressInlineTrailingConstraint = [_progressRow.trailingAnchor
        constraintEqualToAnchor:self.centerXAnchor constant:-CLLayoutFullScreenInlineLeftCentreGap];
    _progressInlineCenterYConstraint = [_progressRow.centerYAnchor
        constraintEqualToAnchor:buttons.centerYAnchor];
    _transportInlineBottomConstraint = [buttons.bottomAnchor
        constraintEqualToAnchor:self.bottomAnchor constant:-CLLayoutFullScreenInlineBottomInset];
    _nowPlayingInlineTrailingConstraint = [_nowPlayingButton.trailingAnchor
        constraintEqualToAnchor:_songDetailsToggleButton.leadingAnchor
        constant:-CLLayoutFullScreenInlineControlGap];
    _songDetailsToggleTrailingConstraint = [_songDetailsToggleButton.trailingAnchor
        constraintEqualToAnchor:self.trailingAnchor constant:-12.0];
    _songDetailsToggleNormalCenterConstraint = [_songDetailsToggleButton.centerYAnchor
        constraintEqualToAnchor:buttons.centerYAnchor];
    _songDetailsToggleHiddenBottomConstraint = [_songDetailsToggleButton.bottomAnchor
        constraintEqualToAnchor:self.bottomAnchor
        constant:-CLLayoutFullScreenAutoHiddenChevronBottomInset];

    [NSLayoutConstraint activateConstraints:@[
        [_panelView.topAnchor constraintEqualToAnchor:self.topAnchor constant:CLLayoutFullScreenLyricsTop],
        [_panelView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:CLLayoutFullPanelLyricsInset],
        [self.trailingAnchor constraintEqualToAnchor:_panelView.trailingAnchor constant:CLLayoutFullPanelLyricsInset],
        // The bottom pixel of the line follows the bottom of the lyrics clip,
        // without changing the dimensions of either the panel or the footer.
        [_lyricsDivider.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_lyricsDivider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_lyricsDivider.bottomAnchor constraintEqualToAnchor:_panelView.bottomAnchor],
        [_lyricsDivider.heightAnchor constraintEqualToConstant:CLLayoutFullScreenLyricsDividerThickness],
        [_statusLabel.centerYAnchor constraintEqualToAnchor:_panelView.centerYAnchor],
        [_statusLabel.leadingAnchor constraintEqualToAnchor:_panelView.leadingAnchor constant:CLLayoutPanelTextInset],
        [_panelView.trailingAnchor constraintEqualToAnchor:_statusLabel.trailingAnchor constant:CLLayoutPanelTextInset],

        // Compact song metadata sits just above CarPlay's dock. The timeline
        // stays immediately above it, instead of being pinned to the bottom.
        [text.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [text.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor multiplier:CLLayoutFullScreenSongInfoWidthRatio],
        [text.heightAnchor constraintEqualToConstant:CLLayoutFullScreenSongInfoHeight],
        [text.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-CLLayoutFullScreenFooterBottom],

        _progressToSongConstraint,
        [_progressRow.heightAnchor constraintEqualToConstant:kCLFullScreenProgressHeight],
        _progressExpandedLeadingConstraint,
        _progressExpandedTrailingConstraint,

        _transportRowHeightConstraint,
        _transportWidthConstraint,
        _transportLeadingCenterConstraint,
        _transportToSeparatorConstraint,
        [_nowPlayingSeparator.centerYAnchor constraintEqualToAnchor:buttons.centerYAnchor],
        [_nowPlayingSeparator.heightAnchor constraintEqualToConstant:32.0],
        [_nowPlayingSeparator.widthAnchor constraintEqualToConstant:CLLayoutFullScreenLyricsDividerThickness],
        _separatorToNowPlayingConstraint,
        [_nowPlayingButton.centerYAnchor constraintEqualToAnchor:buttons.centerYAnchor],
        [_nowPlayingButton.heightAnchor constraintEqualToConstant:CLLayoutFullScreenNowPlayingHeight],
        _nowPlayingWidthConstraint,
        _songDetailsToggleTrailingConstraint,
        _songDetailsToggleNormalCenterConstraint,
        [_songDetailsToggleButton.widthAnchor constraintEqualToConstant:44.0],
        [_songDetailsToggleButton.heightAnchor constraintEqualToConstant:44.0],
        _progressBelowTransportConstraint,
        _lyricsBelowSongConstraint,
    ]];
    [self cl_updateFooterMetrics];
    if (CLPrefs.shared.lyricsRememberCollapsed) {
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:CLPrefsActiveDomain()];
        if ([defaults objectForKey:kCLLastSongDetailsCollapsed] != nil &&
            [defaults boolForKey:kCLLastSongDetailsCollapsed])
            [self cl_setSongDetailsCollapsed:YES animated:NO];
    }
    [self setPlaying:NO];
}

- (void)cl_buildProgressRow {
    _progressRow = [[UIView alloc] initWithFrame:CGRectZero];
    _progressRow.translatesAutoresizingMaskIntoConstraints = NO;
    _progressRow.userInteractionEnabled = NO;
    _progressRow.hidden = YES;
    [self addSubview:_progressRow];

    UILabel *(^timeLabel)(NSTextAlignment) = ^UILabel *(NSTextAlignment alignment) {
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];
        label.textColor = UIColor.secondaryLabelColor;
        label.textAlignment = alignment;
        return label;
    };
    _elapsedLabel = timeLabel(NSTextAlignmentLeft);
    _remainingLabel = timeLabel(NSTextAlignmentRight);
    _progressTrack = [[UIView alloc] initWithFrame:CGRectZero];
    _progressTrack.translatesAutoresizingMaskIntoConstraints = NO;
    _progressTrack.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.25];
    _progressTrack.layer.cornerRadius = kCLFullScreenProgressBarThickness / 2.0;
    _progressTrack.clipsToBounds = YES;
    // The fill is laid out by hand (a width that changes twice a second is not a constraint).
    _progressFill = [[UIView alloc] initWithFrame:CGRectZero];
    _progressFill.backgroundColor = UIColor.labelColor;
    _progressFill.layer.cornerRadius = kCLFullScreenProgressBarThickness / 2.0;
    [_progressTrack addSubview:_progressFill];
    for (UIView *view in @[ _elapsedLabel, _progressTrack, _remainingLabel ]) [_progressRow addSubview:view];

    [NSLayoutConstraint activateConstraints:@[
        [_elapsedLabel.leadingAnchor constraintEqualToAnchor:_progressRow.leadingAnchor],
        [_elapsedLabel.widthAnchor constraintEqualToConstant:kCLFullScreenTimeWidth],
        [_elapsedLabel.centerYAnchor constraintEqualToAnchor:_progressRow.centerYAnchor],
        [_progressRow.trailingAnchor constraintEqualToAnchor:_remainingLabel.trailingAnchor],
        [_remainingLabel.widthAnchor constraintEqualToConstant:kCLFullScreenTimeWidth],
        [_remainingLabel.centerYAnchor constraintEqualToAnchor:_progressRow.centerYAnchor],
        [_progressTrack.leadingAnchor constraintEqualToAnchor:_elapsedLabel.trailingAnchor constant:kCLFullScreenTimeGap],
        [_remainingLabel.leadingAnchor constraintEqualToAnchor:_progressTrack.trailingAnchor constant:kCLFullScreenTimeGap],
        [_progressTrack.heightAnchor constraintEqualToConstant:kCLFullScreenProgressBarThickness],
        [_progressTrack.centerYAnchor constraintEqualToAnchor:_progressRow.centerYAnchor],
    ]];
}

- (void)cl_setSongDetailsCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    if (_songDetailsCollapsed == collapsed) return;
    // Resolve the existing layout first, then animate the transport row,
    // timeline, and bottom edge of the lyric viewport together.
    [self layoutIfNeeded];
    _songDetailsCollapsed = collapsed;
    // cl_updateFooterMetrics switches all necessary constraints as one mode
    // change, including the wide inline and narrow stacked variants.
    // Use a 34pt transport row when metadata is hidden. The buttons retain
    // full-sized touch targets and the stack accepts touches beyond its
    // shorter layout bounds, while their images become visibly smaller.
    _transportRowHeightConstraint.constant =
        collapsed ? CLLayoutFullScreenCollapsedRowHeight : kCLFullScreenRowHeight;
    _transportStack.verticalHitExpansion =
        collapsed ? (44.0 - CLLayoutFullScreenCollapsedRowHeight) / 2.0 : 0.0;
    [self cl_updateFooterMetrics];
    _textStack.hidden = collapsed;
    [_titleMarquee stop];
    [_artistMarquee stop];

    UIButtonConfiguration *config = _songDetailsToggleButton.configuration;
    config.image = CLSymbol(collapsed ? @"chevron.up" : @"chevron.down",
                            12.0, UIImageSymbolWeightMedium);
    _songDetailsToggleButton.configuration = config;
    _songDetailsToggleButton.accessibilityLabel =
        collapsed ? @"Show song details" : @"Hide song details";
    _songDetailsToggleButton.accessibilityHint =
        collapsed ? @"Show title and artist" : @"More room for lyrics";

    // The host's original icons remain intact. Scaling their UIImageViews
    // keeps the transport actions, tint and active playback glyph unchanged.
    void (^applyVisualsAndLayout)(void) = ^{
        CGAffineTransform transform = collapsed ? CGAffineTransformMakeScale(0.77, 0.77)
                                                : CGAffineTransformIdentity;
        for (UIButton *button in @[ self->_previousButton, self->_playButton, self->_nextButton ]) {
            button.imageView.transform = transform;
        }
        [self layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.22 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:applyVisualsAndLayout
                         completion:^(BOOL finished) {
            if (!self->_songDetailsCollapsed) [self cl_updateSongMarquees];
        }];
    } else {
        applyVisualsAndLayout();
        [self cl_updateSongMarquees];
    }
}

- (void)cl_toggleSongDetails:(id)sender {
    if (_controlsAutoHidden) { [self cl_revealPlaybackControls:YES]; return; }
    [self cl_setSongDetailsCollapsed:!_songDetailsCollapsed animated:YES];
    if (CLPrefs.shared.lyricsRememberCollapsed) {
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:CLPrefsActiveDomain()];
        [defaults setBool:_songDetailsCollapsed forKey:kCLLastSongDetailsCollapsed];
    }
    [self cl_scheduleControlAutoHide];
}

- (void)cl_scheduleControlAutoHide {
    [_controlHideTimer invalidate];
    _controlHideTimer = nil;
    // Keep controls visible when paused, during VoiceOver or until opt-in.
    if (!self.window || !_playing || _controlsAutoHidden ||
        !CLPrefs.shared.lyricsAutoHideControls || UIAccessibilityIsVoiceOverRunning()) return;
    __weak typeof(self) weakSelf = self;
    _controlHideTimer = [NSTimer timerWithTimeInterval:CLPrefs.shared.lyricsAutoHideSeconds
                                             repeats:NO block:^(NSTimer *timer) {
        CLLyricsFullScreenView *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_controlHideTimer = nil;
        [strongSelf cl_hidePlaybackControls];
    }];
    [NSRunLoop.mainRunLoop addTimer:_controlHideTimer forMode:NSRunLoopCommonModes];
}

- (void)cl_hidePlaybackControls {
    if (_controlsAutoHidden || !self.window || !_playing ||
        !CLPrefs.shared.lyricsAutoHideControls || UIAccessibilityIsVoiceOverRunning()) return;
    [self layoutIfNeeded];
    _controlsAutoHidden = YES;
    _revealControlsTap.enabled = YES;
    // Keep only one vertical arrow constraint active at a time so it can
    // slide down without pulling the now-invisible playback row with it.
    [NSLayoutConstraint deactivateConstraints:@[
        _lyricsBelowSongConstraint, _songDetailsToggleNormalCenterConstraint,
    ]];
    [NSLayoutConstraint activateConstraints:@[
        _lyricsWhenControlsHiddenConstraint, _songDetailsToggleHiddenBottomConstraint,
    ]];
    // The line belongs to the playback footer, not the lyrics-only view.
    _lyricsDivider.hidden = YES;
    // When the transport is hidden, the chevron is a restore control,
    // regardless of whether the song details were previously collapsed.
    UIButtonConfiguration *hiddenChevron = _songDetailsToggleButton.configuration;
    hiddenChevron.image = CLSymbol(@"chevron.up", 12.0, UIImageSymbolWeightMedium);
    _songDetailsToggleButton.configuration = hiddenChevron;
    _songDetailsToggleButton.accessibilityLabel = @"Show playback controls";
    _songDetailsToggleButton.accessibilityHint = @"Reveal the transport buttons and progress";
    NSTimeInterval duration = UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.24;
    [UIView animateWithDuration:duration delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_transportStack.alpha = 0.0;
        self->_nowPlayingButton.alpha = 0.0;
        self->_nowPlayingSeparator.alpha = 0.0;
        self->_progressRow.alpha = 0.0;
        self->_textStack.alpha = 0.0;
        [self layoutIfNeeded];
    } completion:nil];
}

- (void)cl_revealPlaybackControls:(BOOL)animated {
    if (!_controlsAutoHidden) { [self cl_scheduleControlAutoHide]; return; }
    _controlsAutoHidden = NO;
    _revealControlsTap.enabled = NO;
    [NSLayoutConstraint deactivateConstraints:@[
        _lyricsWhenControlsHiddenConstraint, _songDetailsToggleHiddenBottomConstraint,
    ]];
    [NSLayoutConstraint activateConstraints:@[
        _lyricsBelowSongConstraint, _songDetailsToggleNormalCenterConstraint,
    ]];
    _lyricsDivider.hidden = _panelView.hidden;
    // Restore the ordinary disclosure direction: up for collapsed song
    // details, down for expanded, without changing the saved state.
    UIButtonConfiguration *visibleChevron = _songDetailsToggleButton.configuration;
    visibleChevron.image = CLSymbol(_songDetailsCollapsed ? @"chevron.up" : @"chevron.down",
                                   12.0, UIImageSymbolWeightMedium);
    _songDetailsToggleButton.configuration = visibleChevron;
    _songDetailsToggleButton.accessibilityLabel =
        _songDetailsCollapsed ? @"Show song details" : @"Hide song details";
    _songDetailsToggleButton.accessibilityHint =
        _songDetailsCollapsed ? @"Show title and artist" : @"More room for lyrics";
    NSTimeInterval duration = (animated && !UIAccessibilityIsReduceMotionEnabled()) ? 0.24 : 0.0;
    [UIView animateWithDuration:duration delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_transportStack.alpha = 1.0;
        self->_nowPlayingButton.alpha = 1.0;
        self->_nowPlayingSeparator.alpha = 1.0;
        self->_progressRow.alpha = 1.0;
        self->_textStack.alpha = 1.0;
        [self layoutIfNeeded];
    } completion:nil];
    [self cl_scheduleControlAutoHide];
}

- (void)cl_revealControlsFromTap:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateRecognized)
        [self cl_revealPlaybackControls:YES];
}

- (void)cl_updateFooterMetrics {
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (_hasCachedFooterMetrics && fabs(width - _cachedFooterWidth) < 0.1 &&
        fabs(height - _cachedFooterHeight) < 0.1 &&
        fabs(_buttonHeight - _cachedButtonHeight) < 0.1 &&
        _cachedCollapsedState == _songDetailsCollapsed) return;
    _hasCachedFooterMetrics = YES;
    _cachedFooterWidth = width;
    _cachedFooterHeight = height;
    _cachedButtonHeight = _buttonHeight;
    _cachedCollapsedState = _songDetailsCollapsed;
    CGFloat scale = CLLayoutFullScreenSpacingScale(height);
    BOOL compact = CLLayoutFullScreenUsesCompactFooter(width);
    BOOL inlineFooter = _songDetailsCollapsed &&
                        CLLayoutFullScreenUsesInlineCollapsedFooter(width);

    // Constraints must be mutually exclusive: the progress row cannot sit
    // below the transport and alongside it at the same time. Also handle
    // resizing/rotation while the song metadata is already collapsed.
    if (inlineFooter != _inlineFooterActive) {
        if (inlineFooter) {
            [NSLayoutConstraint deactivateConstraints:@[
                _progressBelowTransportConstraint,
                _transportLeadingCenterConstraint,
                _progressExpandedLeadingConstraint,
                _progressExpandedTrailingConstraint,
                _progressToSongConstraint,
                _progressToFooterConstraint,
            ]];
            [NSLayoutConstraint activateConstraints:@[
                _progressInlineLeadingConstraint,
                _progressInlineTrailingConstraint,
                _progressInlineCenterYConstraint,
                _transportInlineBottomConstraint,
                _nowPlayingInlineTrailingConstraint,
            ]];
        } else {
            [NSLayoutConstraint deactivateConstraints:@[
                _progressInlineLeadingConstraint,
                _progressInlineTrailingConstraint,
                _progressInlineCenterYConstraint,
                _transportInlineBottomConstraint,
                _nowPlayingInlineTrailingConstraint,
            ]];
            [NSLayoutConstraint activateConstraints:@[
                _progressExpandedLeadingConstraint,
                _progressExpandedTrailingConstraint,
                _progressBelowTransportConstraint,
                _transportLeadingCenterConstraint,
            ]];
        }
        _inlineFooterActive = inlineFooter;
    }
    if (!inlineFooter) {
        // Original expanded player or narrow-screen collapsed fallback.
        _progressToSongConstraint.active = !_songDetailsCollapsed;
        _progressToFooterConstraint.active = _songDetailsCollapsed;
    }

    CGFloat gap = inlineFooter ? CLLayoutFullScreenInlineSeparatorGapForWidth(width) :
                  CLLayoutFullScreenFooterGapForWidth(width);
    _songDetailsToggleTrailingConstraint.constant = inlineFooter ?
        -CLLayoutFullScreenInlineRightInsetForWidth(width) : -12.0;
    _nowPlayingInlineTrailingConstraint.constant =
        -CLLayoutFullScreenInlineControlGapForWidth(width);
    CGFloat inlineLeading = CLLayoutFullScreenInlineUsesNarrowSplit(width) ?
        CLLayoutFullScreenInlineNarrowProgressInset : CLLayoutFullScreenInlineLeftInset;
    _progressInlineLeadingConstraint.constant = inlineLeading;
    _progressInlineTrailingConstraint.constant =
        CLLayoutFullScreenInlineProgressEndForWidth(width) - width / 2.0;
    _progressBelowTransportConstraint.constant = -CLLayoutFullScreenCompactGap * scale;
    _lyricsBelowSongConstraint.constant = -CLLayoutFullScreenLyricsGap * scale;
    _nowPlayingWidthConstraint.constant = CLLayoutFullScreenNowPlayingWidthForWidth(width);
    _transportWidthConstraint.constant = inlineFooter
        ? CLLayoutFullScreenInlineTransportWidthForWidth(width)
        : _songDetailsCollapsed
            ? CLLayoutFullScreenCollapsedTransportWidthForWidth(width, _buttonHeight)
            : CLLayoutFullScreenTransportWidthForWidth(width, _buttonHeight);
    _transportToSeparatorConstraint.constant = -gap;
    _separatorToNowPlayingConstraint.constant = -gap;
    CGFloat groupWidth = _transportWidthConstraint.constant + _nowPlayingWidthConstraint.constant +
                         2.0 * gap + CLLayoutFullScreenFooterSeparatorWidth;
    _transportLeadingCenterConstraint.constant = -groupWidth / 2.0;

    // In collapsed mode maintain a 44pt-tall hit area, even though the row
    // itself is 34pt; glyphs are scaled independently to 77% of normal.
    // Expanded mode returns to the host's original button dimensions.
    CGFloat buttonWidth = inlineFooter
        ? 44.0 : _songDetailsCollapsed && !compact
            ? 44.0 : _buttonHeight + (compact ? 0.0 : kCLFullScreenTransportExtraWidth);
    CGFloat touchHeight = _songDetailsCollapsed ? 44.0 : _buttonHeight;
    for (UIButton *button in @[ _previousButton, _playButton, _nextButton ]) {
        for (NSLayoutConstraint *constraint in button.constraints) {
            if (constraint.firstAttribute == NSLayoutAttributeWidth &&
                fabs(constraint.constant - buttonWidth) > 0.1)
                constraint.constant = buttonWidth;
            else if (constraint.firstAttribute == NSLayoutAttributeHeight &&
                     fabs(constraint.constant - touchHeight) > 0.1)
                constraint.constant = touchHeight;
        }
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self cl_updateFooterMetrics];
    // The separator only divides lyrics from a visible playback footer.
    // Layout callbacks must not resurrect it while the controls are hidden.
    _lyricsDivider.hidden = _panelView.hidden || _controlsAutoHidden;
    [self cl_layoutProgressFill];
    [self cl_updateSongMarquees];
}

// The full-screen labels are not Spotify's labels and must be animated independently.
// This runs after layout (when compressed UILabel widths are known); the helper keeps
// the same layer/animation while nothing changes, so playback ticks don't restart it.
- (void)cl_updateSongMarquees {
    if (_textStack.isHidden) {
        [_titleMarquee stop];
        [_artistMarquee stop];
        return;
    }
    [_titleMarquee updateForLabel:_titleLabel sourceText:_titleLabel.text];
    [_artistMarquee updateForLabel:_artistLabel sourceText:_artistLabel.text];
}

- (void)cl_layoutProgressFill {
    CGRect track = _progressTrack.bounds;
    CGRect fill = CGRectMake(0.0, 0.0, round(CGRectGetWidth(track) * _progressFraction), CGRectGetHeight(track));
    if (!CGRectEqualToRect(_progressFill.frame, fill)) _progressFill.frame = fill;
}

/// "3:07" / "1:02:07".
static NSString *CLTimeText(NSTimeInterval seconds) {
    NSInteger total = (NSInteger)floor(MAX(0.0, seconds));
    NSInteger hours = total / 3600, minutes = (total / 60) % 60, rest = total % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)minutes, (long)rest];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)minutes, (long)rest];
}

/// Where the song is now (interpolated from the last MediaRemote sample), on the bar and in the
/// two times; hidden while the length is unknown (radio, some ads).
- (void)cl_updateProgress {
    CLPlaybackState *state = _playbackState;
    NSTimeInterval duration = state.duration;
    BOOL known = duration > 0.0 && isfinite(duration);
    BOOL shown = known && !_progressHiddenByPreference;
    if (_progressRow.isHidden == shown) _progressRow.hidden = !shown;
    if (!shown) return;
    NSTimeInterval elapsed = MIN(duration, MAX(0.0, [state elapsedNow]));
    _progressFraction = (CGFloat)(elapsed / duration);
    NSString *elapsedText = CLTimeText(elapsed);
    NSString *remainingText = [@"-" stringByAppendingString:CLTimeText(duration - elapsed)];
    if (![_elapsedLabel.text isEqualToString:elapsedText]) _elapsedLabel.text = elapsedText;
    if (![_remainingLabel.text isEqualToString:remainingText]) _remainingLabel.text = remainingText;
    [self cl_layoutProgressFill];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_controlHideTimer invalidate];
    _controlHideTimer = nil;
    if (!self.window && _controlsAutoHidden) [self cl_revealPlaybackControls:NO];
    if (self.window) [self cl_scheduleControlAutoHide];
    [_progressTimer invalidate];
    _progressTimer = nil;
    if (!self.window) {
        [_titleMarquee stop];
        [_artistMarquee stop];
        return;
    }
    [self setNeedsLayout];
    // A block timer holding self weakly: the view can go away without anyone stopping it first.
    __weak typeof(self) weakSelf = self;
    _progressTimer = [NSTimer timerWithTimeInterval:kCLFullScreenProgressTick repeats:YES block:^(NSTimer *timer) {
        CLUISafePerform(@"full screen progress", ^{ [weakSelf cl_updateProgress]; });
    }];
    [NSRunLoop.mainRunLoop addTimer:_progressTimer forMode:NSRunLoopCommonModes];
    [self cl_updateProgress];
}

- (void)dealloc {
    [_progressTimer invalidate];
    [_titleMarquee stop];
    [_artistMarquee stop];
}

/// The native navigation bar owns Back. Both play/pause and the return icon
/// remain accessible to CarPlay's focus system.
- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    return @[ _playButton, _nowPlayingButton ];
}

#pragma mark - Public API

- (void)setTitle:(NSString *)title artist:(NSString *)artist {
    NSString *titleText = title.length ? title : nil;
    NSString *artistText = artist.length ? artist : nil;
    if (!CLSameText(_titleLabel.text, titleText)) _titleLabel.text = titleText;
    if (!CLSameText(_artistLabel.text, artistText)) _artistLabel.text = artistText;
    if (_titleLabel.isHidden != (titleText == nil)) _titleLabel.hidden = (titleText == nil);
    if (_artistLabel.isHidden != (artistText == nil)) _artistLabel.hidden = (artistText == nil);
    BOOL separatorHidden = (titleText == nil || artistText == nil);
    if (_songSeparatorView.isHidden != separatorHidden) _songSeparatorView.hidden = separatorHidden;
    [self cl_updateSongMarquees];
}

- (void)setPlaying:(BOOL)playing {
    BOOL changed = (_playing != playing);
    _playing = playing;
    if (changed) {
        if (!playing) [self cl_revealPlaybackControls:NO];
        [self cl_scheduleControlAutoHide];
    }
    _playButton.accessibilityLabel = playing ? @"Pause" : @"Play";
    if (_hasHostPlayImage) return;
    [_playButton setImage:CLSymbol(playing ? @"pause.fill" : @"play.fill", 22.0, UIImageSymbolWeightSemibold)
                 forState:UIControlStateNormal];
}

- (void)setPreviousImage:(UIImage *)previous playPauseImage:(UIImage *)playPause
               nextImage:(UIImage *)next buttonHeight:(CGFloat)buttonHeight {
    if (previous && [_previousButton imageForState:UIControlStateNormal] != previous) {
        [_previousButton setImage:previous forState:UIControlStateNormal];
    }
    if (next && [_nextButton imageForState:UIControlStateNormal] != next) {
        [_nextButton setImage:next forState:UIControlStateNormal];
    }
    if (playPause) {
        _hasHostPlayImage = YES;
        if ([_playButton imageForState:UIControlStateNormal] != playPause) {
            [_playButton setImage:playPause forState:UIControlStateNormal];
        }
    }
    // The row is 44 pt tall: the host's two sizes (36, 44) fit, anything else keeps the last one.
    if (buttonHeight >= 20.0 && buttonHeight <= kCLFullScreenRowHeight && fabs(buttonHeight - _buttonHeight) > 0.5) {
        _buttonHeight = buttonHeight;
        for (NSLayoutConstraint *constraint in _transportSizeConstraints) {
            if (constraint.firstAttribute == NSLayoutAttributeWidth) constraint.constant = buttonHeight + kCLFullScreenTransportExtraWidth;
            if (constraint.firstAttribute == NSLayoutAttributeHeight) constraint.constant = buttonHeight;
        }
        // A host image-size refresh must not undo the collapsed layout's
        // larger touch area and compact visual transport dimensions.
        if (_songDetailsCollapsed) [self cl_updateFooterMetrics];
    }
}

// Compact full-screen lyrics intentionally has no mirrored shuffle/repeat row.
- (void)cl_syncHostPlayModeImages {}
- (void)setHostPlayModeButtons:(NSArray<UIButton *> *)sources hostWidth:(CGFloat)hostWidth {
    (void)sources;
    (void)hostWidth;
}

- (void)setMicrophoneImage:(UIImage *)image {
    (void)image; // Preserve the back chevron; never replace it with a mic glyph
}

- (void)setPlaybackState:(CLPlaybackState *)state {
    _playbackState = state;
    [self cl_updateProgress];
}

- (UIView *)progressView {
    return _progressRow;
}

- (void)setProgressHidden:(BOOL)hidden {
    if (_progressHiddenByPreference == hidden) return;
    _progressHiddenByPreference = hidden;
    [self cl_updateProgress];
}

- (void)setAccentColor:(UIColor *)color {
    // Native progress must remain legible in both light and dark appearances.
    // The old artwork Accent preference is not a progress-bar theme.
    UIColor *fill = UIColor.labelColor;
    // The full-screen artist should follow the SONG TITLE in dark appearance,
    // not an artwork accent that may be nearly black against the backdrop.
    UIColor *titleColor = [_titleMarquee visibleColorForLabel:_titleLabel] ?: UIColor.labelColor;
    UIColor *resolved = [titleColor resolvedColorWithTraitCollection:self.traitCollection];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    BOOL lightTitle = [resolved getRed:&r green:&g blue:&b alpha:&a] &&
                      (0.2126*r + 0.7152*g + 0.0722*b) > 0.65 && a > 0.1;
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark || lightTitle;
    UIColor *artist = dark ? titleColor : UIColor.secondaryLabelColor;
    if (![_progressFill.backgroundColor isEqual:fill]) _progressFill.backgroundColor = fill;
    [_artistMarquee setVisibleTextColor:artist forLabel:_artistLabel];
    [self cl_updateSongMarquees];
}

- (void)setStatusText:(NSString *)text {
    NSString *value = text.length ? text : nil;
    if (!((value == nil && _statusLabel.text == nil) || [_statusLabel.text isEqualToString:value])) _statusLabel.text = value;
    BOOL hidden = (value == nil);
    if (_statusLabel.isHidden != hidden) _statusLabel.hidden = hidden;
}

- (void)applyPrefs {
    [_panelView applyPrefs];
    if (!CLPrefs.shared.lyricsAutoHideControls && _controlsAutoHidden)
        [self cl_revealPlaybackControls:NO];
    [self cl_scheduleControlAutoHide];
    [self cl_updateSongMarquees];
}

#pragma mark - Actions

// UIKit calls these straight from the touch handler, outside every hook: nothing below may raise.

- (void)cl_setNowPlayingPressed:(BOOL)pressed {
    [UIView animateWithDuration:0.08 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        _nowPlayingButton.alpha = pressed ? 0.45 : 1.0;
    } completion:nil];
}

- (void)cl_nowPlayingTouchDown:(id)sender {
    [self cl_setNowPlayingPressed:YES];
}

- (void)cl_nowPlayingTouchUp:(id)sender {
    [self cl_setNowPlayingPressed:NO];
}

- (void)cl_nowPlayingTapped:(id)sender {
    CLUISafePerform(@"return to native Now Playing", ^{
        [self.delegate lyricsFullScreenViewDidRequestClose:self];
    });
}

- (CLPlaybackCommand)cl_commandForButton:(id)sender {
    if (sender == _previousButton) return CLPlaybackCommandPreviousTrack;
    if (sender == _nextButton) return CLPlaybackCommandNextTrack;
    return CLPlaybackCommandTogglePlayPause;
}

- (void)cl_transportTouchDown:(id)sender {
    [self cl_scheduleControlAutoHide];
    CLUISafePerform(@"full screen transport down", ^{
        [self.delegate lyricsFullScreenView:self didSendEvents:UIControlEventTouchDown forCommand:[self cl_commandForButton:sender]];
    });
}

- (void)cl_transportTouchUp:(id)sender {
    [self cl_scheduleControlAutoHide];
    CLUISafePerform(@"full screen transport up", ^{
        [self.delegate lyricsFullScreenView:self didSendEvents:UIControlEventTouchUpInside
                                 forCommand:[self cl_commandForButton:sender]];
    });
}

@end
