// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/skin_service.dart';
import 'crossamp_theme.dart';
import 'skin/classic_auxiliary_panel.dart';
import 'skin/sprite_atlas.dart';
import 'mobile/mobile_navigation_shell.dart';

/// Feature chrome travels with Flutter's captured themes to dialog routes.
class CrossAmpFeatureScope extends StatelessWidget {
  const CrossAmpFeatureScope(
      {super.key,
      required this.child,
      this.skin,
      this.mobile = false,
      this.scale = 1,
      this.onDrag,
      this.onClose,
      this.onResizeStart,
      this.onResizeUpdate,
      this.onResizeEnd})
      : assert(scale == 1 || scale == 2);

  final Widget child;
  final SkinImageCache? skin;
  final bool mobile;
  final double scale;
  final VoidCallback? onDrag;
  final VoidCallback? onClose, onResizeEnd;
  final ValueChanged<Offset>? onResizeStart, onResizeUpdate;

  static CrossAmpFeatureStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FeatureTheme>()?.style ??
      CrossAmpFeatureStyle(
          skin: null,
          mobile: Theme.of(context).platform == TargetPlatform.android ||
              Theme.of(context).platform == TargetPlatform.iOS,
          scale: 1,
          onDrag: null);

  @override
  Widget build(BuildContext context) {
    final style = CrossAmpFeatureStyle(
        skin: skin,
        mobile: mobile,
        scale: scale,
        onDrag: onDrag,
        onClose: onClose,
        onResizeStart: onResizeStart,
        onResizeUpdate: onResizeUpdate,
        onResizeEnd: onResizeEnd);
    return _FeatureTheme(
        style: style, child: Theme(data: style.theme, child: child));
  }
}

@immutable
class CrossAmpFeatureStyle {
  CrossAmpFeatureStyle(
      {required this.skin,
      required this.mobile,
      required this.scale,
      required this.onDrag,
      this.onClose,
      this.onResizeStart,
      this.onResizeUpdate,
      this.onResizeEnd})
      : palette = CrossAmpPalette.forSkin(skin),
        theme = CrossAmpTheme.forSkin(skin, mobile: mobile);

  final SkinImageCache? skin;
  final bool mobile;
  final double scale;
  final VoidCallback? onDrag;
  final VoidCallback? onClose, onResizeEnd;
  final ValueChanged<Offset>? onResizeStart, onResizeUpdate;
  final CrossAmpPalette palette;
  final ThemeData theme;
}

class _FeatureTheme extends InheritedTheme {
  const _FeatureTheme({required this.style, required super.child});
  final CrossAmpFeatureStyle style;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      _FeatureTheme(style: style, child: child);

  @override
  bool updateShouldNotify(_FeatureTheme oldWidget) =>
      oldWidget.style.skin != style.skin ||
      oldWidget.style.mobile != style.mobile ||
      oldWidget.style.scale != style.scale ||
      oldWidget.style.onDrag != style.onDrag ||
      oldWidget.style.onClose != style.onClose ||
      oldWidget.style.onResizeStart != style.onResizeStart ||
      oldWidget.style.onResizeUpdate != style.onResizeUpdate ||
      oldWidget.style.onResizeEnd != style.onResizeEnd;
}

/// A readable route within the same frame family as the main playlist.
class CrossAmpPage extends StatelessWidget {
  const CrossAmpPage(
      {super.key,
      required this.title,
      required this.body,
      this.actions = const [],
      this.leading,
      this.automaticallyImplyLeading = true,
      this.onClose,
      this.backgroundColor,
      this.onResizeStart,
      this.onResizeUpdate,
      this.onResizeEnd});

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final VoidCallback? onClose;
  final Color? backgroundColor;
  final ValueChanged<Offset>? onResizeStart, onResizeUpdate;
  final VoidCallback? onResizeEnd;

  @override
  Widget build(BuildContext context) {
    final style = CrossAmpFeatureScope.of(context);
    final sharedNavigation =
        style.mobile && MobileNavigationScope.maybeOf(context) != null;
    final canBack = automaticallyImplyLeading && Navigator.canPop(context);
    final close = onClose ??
        (canBack ? () => Navigator.maybePop(context) : style.onClose);
    final content = ColoredBox(
        color: backgroundColor ?? style.palette.background, child: body);
    return Scaffold(
      backgroundColor: backgroundColor ?? style.palette.background,
      body: style.mobile
          ? SafeArea(
              child: Column(children: [
              _MobileHeader(
                  title: title,
                  style: style,
                  leading: sharedNavigation
                      ? null
                      : leading ??
                          (close == null
                              ? null
                              : IconButton(
                                  tooltip: onClose == null ? 'Back' : 'Close',
                                  onPressed: close,
                                  icon: Icon(onClose == null
                                      ? Icons.arrow_back
                                      : Icons.close))),
                  actions: actions),
              Expanded(child: content),
            ]))
          : ClassicAuxiliaryPanel(
              title: title,
              skin: style.skin,
              scale: style.scale,
              onDrag: style.onDrag,
              onClose: close ?? () {},
              showClose: close != null,
              onResizeStart: onResizeStart ?? style.onResizeStart,
              onResizeUpdate: onResizeUpdate ?? style.onResizeUpdate,
              onResizeEnd: onResizeEnd ?? style.onResizeEnd,
              child: Column(children: [
                if (leading != null || actions.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                      child: Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (leading != null) leading!,
                                ...actions
                              ]))),
                Expanded(child: content),
              ])),
    );
  }
}

class _MobileHeader extends StatelessWidget {
  const _MobileHeader(
      {required this.title,
      required this.style,
      this.leading,
      this.actions = const []});
  final String title;
  final CrossAmpFeatureStyle style;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _MobileHeaderPainter(style),
        child: Material(
            color: Colors.transparent,
            child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(children: [
                            if (leading != null)
                              SizedBox(width: 48, child: leading!),
                            Expanded(
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                    child: Semantics(
                                        header: true,
                                        child: Text(title,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium!
                                                .copyWith(
                                                    fontFamily: 'monospace',
                                                    color: style.palette.accent,
                                                    fontWeight:
                                                        FontWeight.bold))))),
                          ])),
                      if (actions.isNotEmpty)
                        Align(
                            alignment: Alignment.centerRight,
                            child: Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 4,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: actions)),
                    ]))),
      );
}

class _MobileHeaderPainter extends CustomPainter {
  _MobileHeaderPainter(this.style);
  final CrossAmpFeatureStyle style;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = style.palette.surface);
    final image = style.skin?.pledit;
    if (image != null) {
      // Reuse the original top-edge pixels, never the PLAYLIST caption or
      // buttons. Readable text/touch targets are laid out independently.
      for (var x = 0.0; x < size.width; x += 25) {
        paintSprite(canvas, image, const Rect.fromLTWH(127, 0, 25, 3),
            Rect.fromLTWH(x, 0, math.min(25, size.width - x), 3));
      }
    }
    canvas.drawRect(
        Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
        Paint()
          ..color = style.palette.line
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_MobileHeaderPainter oldDelegate) =>
      oldDelegate.style.skin != style.skin;
}

/// Classic dialog shell, constrained by the route and keyboard's view insets.
/// Its child determines its height; long editors should supply a bounded column.
class CrossAmpDialogFrame extends StatelessWidget {
  const CrossAmpDialogFrame(
      {super.key,
      required this.title,
      required this.child,
      this.maxWidth = 720,
      this.maxHeight,
      this.insetPadding});
  final String title;
  final Widget child;
  final double maxWidth;
  final double? maxHeight;
  final EdgeInsets? insetPadding;

  @override
  Widget build(BuildContext context) {
    final style = CrossAmpFeatureScope.of(context);
    final media = MediaQuery.of(context);
    final smallViewport = media.size.height - media.viewInsets.vertical < 240;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding ??
          EdgeInsets.all(smallViewport
              ? 4
              : style.mobile
                  ? 12
                  : 24),
      child: LayoutBuilder(builder: (context, constraints) {
        final height =
            math.min(maxHeight ?? constraints.maxHeight, constraints.maxHeight);
        final content = style.mobile
            ? DecoratedBox(
                decoration: BoxDecoration(
                    color: style.palette.background,
                    border: Border.all(color: style.palette.line)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _MobileHeader(
                      title: title,
                      style: style,
                      leading: IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.maybePop(context),
                          icon: const Icon(Icons.close))),
                  Flexible(fit: FlexFit.loose, child: child),
                ]))
            : ClassicAuxiliaryPanel(
                title: title,
                skin: style.skin,
                scale: style.scale,
                shrinkWrap: true,
                onClose: () => Navigator.maybePop(context),
                child: child);
        return ConstrainedBox(
          key: const ValueKey('crossamp-dialog-surface'),
          constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: height),
          child: content,
        );
      }),
    );
  }
}

/// AlertDialog-compatible content with the shared classic frame.
class CrossAmpDialog extends StatelessWidget {
  const CrossAmpDialog(
      {super.key,
      this.title,
      this.content,
      this.actions,
      this.scrollable = false,
      this.contentPadding,
      this.insetPadding});
  final Widget? title, content;
  final List<Widget>? actions;
  final bool scrollable;
  final EdgeInsetsGeometry? contentPadding;
  final EdgeInsets? insetPadding;

  @override
  Widget build(BuildContext context) {
    final textTitle = title is Text ? (title as Text).data : null;
    return CrossAmpDialogFrame(
        title: textTitle ?? 'CrossAmp',
        maxWidth: 560,
        insetPadding: insetPadding,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null && textTitle == null)
                Padding(padding: const EdgeInsets.all(12), child: title),
              if (content != null)
                Flexible(
                    fit: FlexFit.loose,
                    child: SingleChildScrollView(
                        padding: contentPadding ?? const EdgeInsets.all(12),
                        child: content)),
              if (actions?.isNotEmpty ?? false)
                Flexible(
                    fit: FlexFit.loose,
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                        child: Align(
                            alignment: Alignment.centerRight,
                            child: Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 8,
                                runSpacing: 8,
                                children: actions!)))),
            ]));
  }
}

class CrossAmpSimpleDialog extends StatelessWidget {
  const CrossAmpSimpleDialog(
      {super.key, this.title, this.children, this.contentPadding});
  final Widget? title;
  final List<Widget>? children;
  final EdgeInsetsGeometry? contentPadding;
  @override
  Widget build(BuildContext context) => CrossAmpDialog(
      title: title,
      contentPadding: contentPadding,
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children ?? const []));
}
