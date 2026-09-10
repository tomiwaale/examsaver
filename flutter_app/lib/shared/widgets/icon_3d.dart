import 'package:flutter/material.dart';

/// A brand-tinted 3D icon from `assets/icons/`.
///
/// These are raster, unlike the Material icons used across the rest of the app,
/// so they are meant for hero moments — empty states, onboarding, reward and
/// upgrade screens — at 64px and up. Below roughly 48px the modelling turns to
/// mush and a Material icon reads better and costs less.
///
/// Assets ship as 1x/2x/3x variants; [Image.asset] resolves the right one from
/// the device pixel ratio, so [size] is always in logical pixels.
class Icon3D extends StatefulWidget {
  const Icon3D(
    this.name, {
    super.key,
    this.size = 96,
    this.semanticLabel,
    this.animate = true,
  });

  /// File stem under `assets/icons/`, e.g. `notebook` for `notebook.webp`.
  final String name;

  /// Logical size. Sources are rendered for 96 logical px; much beyond that
  /// and the 3x variant is being upscaled.
  final double size;

  /// Omit for icons that merely decorate text that already says the same
  /// thing — a label here would make screen readers announce it twice.
  final String? semanticLabel;

  /// Slow vertical float. Suits a single hero icon on an otherwise still
  /// screen; turn it off where several are visible at once, since they share
  /// no phase offset and bobbing in lockstep looks mechanical.
  ///
  /// Ignored when the platform asks for reduced motion.
  final bool animate;

  @override
  State<Icon3D> createState() => _Icon3DState();
}

class _Icon3DState extends State<Icon3D> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    // Half of the round trip, since playback reverses — so the icon takes this
    // long to rise and as long again to settle, for a ~2.8s cycle. Slow enough
    // to read as drift rather than a bounce; much faster and it starts
    // competing with the copy for attention.
    duration: const Duration(milliseconds: 1400),
  );

  // Typed as CurvedAnimation rather than Animation so it can be disposed —
  // it attaches a listener to the controller and leaks without that.
  late final CurvedAnimation _float = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPlayback();
  }

  @override
  void didUpdateWidget(covariant Icon3D old) {
    super.didUpdateWidget(old);
    if (old.animate != widget.animate) _syncPlayback();
  }

  void _syncPlayback() {
    // Respect the OS reduce-motion setting: this loops forever, so it is
    // exactly the kind of ambient movement that setting exists to stop.
    final wanted = widget.animate && !MediaQuery.disableAnimationsOf(context);
    if (wanted && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!wanted && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0; // 0 is the un-offset position, so it settles flat.
    }
  }

  @override
  void dispose() {
    _float.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      'assets/icons/${widget.name}.webp',
      width: widget.size,
      height: widget.size,
      // These are always downscaled from the 3x master on anything but a 3x
      // screen, and low quality visibly stair-steps the models' curved edges.
      filterQuality: FilterQuality.medium,
      semanticLabel: widget.semanticLabel,
      excludeFromSemantics: widget.semanticLabel == null,
    );

    if (!widget.animate) return image;

    return AnimatedBuilder(
      animation: _float,
      // Passed as `child` so the asset is not rebuilt on every frame — only
      // the transform above it is.
      child: image,
      builder: (context, child) => Transform.translate(
        // Proportional to size, so the drift reads the same at any scale.
        offset: Offset(0, -_float.value * widget.size * 0.05),
        child: child,
      ),
    );
  }
}
