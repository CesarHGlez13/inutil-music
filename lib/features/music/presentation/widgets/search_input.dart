import 'package:flutter/material.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_ui.dart';
import 'animated_voice_search_button.dart';

class SearchInput extends StatefulWidget {
  const SearchInput({
    required this.onSubmitted,
    required this.hintText,
    required this.tooltip,
    required this.clearTooltip,
    this.onChanged,
    this.onFocusChanged,
    this.onKeyEvent,
    this.onCleared,
    this.onHumSearch,
    this.humSearchTooltip,
    this.initialText = '',
    this.compact = false,
    this.requestFocusOnClear = true,
    this.autofocus = false,
    super.key,
  });

  final ValueChanged<String> onSubmitted;
  final String hintText;
  final String tooltip;
  final String clearTooltip;
  final ValueChanged<String>? onChanged;
  final void Function(bool hasFocus, String text)? onFocusChanged;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final VoidCallback? onCleared;
  final VoidCallback? onHumSearch;
  final String? humSearchTooltip;
  final String initialText;
  final bool compact;
  final bool requestFocusOnClear;
  final bool autofocus;

  @override
  State<SearchInput> createState() => _SearchInputState();
}

class _SearchInputState extends State<SearchInput> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _hadText = false;
  bool _synchronizingInitialText = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _hadText = _controller.text.isNotEmpty;
    _controller.addListener(_handleTextChanged);
    _focusNode.addListener(_handleFocusChanged);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) =>
      widget.onKeyEvent?.call(node, event) ?? KeyEventResult.ignored;

  @override
  void didUpdateWidget(covariant SearchInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText == oldWidget.initialText ||
        widget.initialText == _controller.text) {
      return;
    }

    // A browse-category card can submit a query without typing into this
    // field. Keep the visible value aligned with that external state change,
    // without treating an externally supplied empty value as a user clear.
    _synchronizingInitialText = true;
    _controller.value = TextEditingValue(
      text: widget.initialText,
      selection: TextSelection.collapsed(offset: widget.initialText.length),
    );
    _hadText = widget.initialText.isNotEmpty;
    _synchronizingInitialText = false;
  }

  void _handleTextChanged() {
    final hasText = _controller.text.isNotEmpty;
    if (!_synchronizingInitialText && _hadText && !hasText) {
      widget.onCleared?.call();
    }
    _hadText = hasText;
    if (!_synchronizingInitialText) {
      setState(() {});
    }
  }

  void _handleFocusChanged() {
    if (mounted) {
      setState(() {});
    }
    widget.onFocusChanged?.call(_focusNode.hasFocus, _controller.text);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTextChanged);
    _focusNode.removeListener(_handleFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void submit() => widget.onSubmitted(_controller.text);

    void clear() {
      _controller.clear();
      if (widget.requestFocusOnClear) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusNode.requestFocus();
        });
      }
    }

    final hasText = _controller.text.isNotEmpty;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isAppleSkin =
        appInterfaceThemeFor(context) == AppInterfaceTheme.appleMusic;
    final visual = appVisualThemeFor(context);
    final surfaceColor = isAppleSkin
        ? (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7))
        : isDark
        ? visual.surfaceElevatedDark
        : colors.surfaceContainerHighest.withValues(alpha: 0.72);
    final borderColor = isAppleSkin
        ? (isDark ? Colors.white : Colors.black).withValues(
            alpha: _focusNode.hasFocus ? 0.14 : 0.0,
          )
        : _focusNode.hasFocus
        ? visual.primaryAccent.withValues(alpha: isDark ? 0.55 : 0.45)
        : colors.outlineVariant.withValues(alpha: isDark ? 0.28 : 0.45);
    final radius = BorderRadius.circular(
      isAppleSkin || widget.compact ? 999 : 18,
    );

    return AnimatedContainer(
      key: const ValueKey('search-input-surface'),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: SizedBox(
        width: double.infinity,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          autofocus: widget.autofocus,
          textInputAction: TextInputAction.search,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: isAppleSkin ? FontWeight.w400 : FontWeight.w600,
          ),
          onChanged: widget.onChanged,
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            hintText: isAppleSkin
                ? 'Artistas, canciones, letras y más'
                : widget.hintText,
            hintStyle: theme.textTheme.bodyLarge?.copyWith(
              color: isAppleSkin
                  ? const Color(0xFF8E8E93)
                  : colors.onSurfaceVariant.withValues(alpha: 0.72),
              fontWeight: isAppleSkin ? FontWeight.w400 : FontWeight.w500,
            ),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isDense: widget.compact || isAppleSkin,
            contentPadding: isAppleSkin
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 11)
                : widget.compact
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 11)
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: isAppleSkin ? 20 : 21,
              color: isAppleSkin
                  ? const Color(0xFF8E8E93)
                  : _focusNode.hasFocus
                  ? colors.onSurface
                  : colors.onSurfaceVariant,
            ),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onHumSearch != null)
                  isAppleSkin
                      ? IconButton(
                          key: const ValueKey('search-hum-button'),
                          tooltip:
                              widget.humSearchTooltip ??
                              'Escuchar canción o buscar por voz',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.mic_none_rounded,
                            color: Color(0xFF8E8E93),
                            size: 21,
                          ),
                          onPressed: widget.onHumSearch,
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: AnimatedVoiceSearchButton(
                            key: const ValueKey('search-hum-button'),
                            tooltip:
                                widget.humSearchTooltip ??
                                'Escuchar canción o buscar por voz',
                            compact: true,
                            onPressed: widget.onHumSearch,
                          ),
                        ),
                if (hasText)
                  IconButton(
                    key: const ValueKey('search-clear-button'),
                    tooltip: widget.clearTooltip,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: clear,
                  ),
                if (hasText)
                  IconButton(
                    tooltip: widget.tooltip,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                    onPressed: submit,
                  ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
