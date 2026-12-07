import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/music/presentation/providers/music_providers.dart';
import '../platform/app_platform.dart';
import '../security/inutix_security_guard.dart';
import '../theme/inutil_design_system.dart';
import '../theme/inutix_seasonal_theme.dart';
import 'firebase_auth_service.dart';
import 'firebase_sync_providers.dart';
import 'inutil_inactivity_paused_screen.dart';
import 'music_qr_login_panel.dart';

/// Barrera de autenticación obligatoria (Gatekeeper) para INUTIX MUSIC.
/// Bloquea el uso de la aplicación a usuarios no registrados o sin licencia activa
/// y detiene inmediatamente cualquier reproducción activa si se cierra la sesión.
class InutilAuthGate extends ConsumerStatefulWidget {
  const InutilAuthGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<InutilAuthGate> createState() => _InutilAuthGateState();
}

class _InutilAuthGateState extends ConsumerState<InutilAuthGate> {
  bool _wasAllowed = false;

  void _stopPlaybackSafely() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        unawaited(ref.read(playerControllerProvider.notifier).stop());
      } catch (_) {
        // Isolated widget tests may mount InutilAuthGate without player providers.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: InutixSecurityGuard.instance,
      builder: (context, _) => _buildGate(context),
    );
  }

  Widget _buildGate(BuildContext context) {
    final guard = InutixSecurityGuard.instance;
    final auth = ref.watch(inutilAuthProvider);
    final user = auth.currentUser;
    final integrityOk = guard.verifyGateAccess();
    final allowed =
        integrityOk &&
        user != null &&
        !auth.isKickedOut &&
        !auth.isInactivityPaused &&
        user.licenseValid;

    if (!allowed && _wasAllowed) {
      _stopPlaybackSafely();
    }
    _wasAllowed = allowed;

    // 0. Integridad nativa del APK en release (firma oficial + anti-tamper).
    if (!integrityOk) {
      return _InutixIntegrityBlockedScreen(message: guard.tamperUserMessage);
    }

    // 1. Si no hay usuario autenticado -> Obligatorio Iniciar Sesión / Registrarse
    if (user == null) {
      return const InutilAuthScreen();
    }

    // 2. Sesión expulsada (otro teléfono tomó el control, cuenta borrada o
    //    bloqueada mientras se usaba la app): se muestra el motivo.
    if (auth.isKickedOut) {
      return InutilLicenseExpiredScreen(
        user: user,
        reason: auth.kickedOutReason,
      );
    }

    // 3. Si el usuario está registrado pero sin licencia vigente
    //    (pendiente de aprobación, bloqueado, inactivo o expirado) y NO es admin
    if (!user.licenseValid) {
      return InutilLicenseExpiredScreen(user: user);
    }

    // 4. Cuenta gratuita en pausa automática por inactividad.
    if (auth.isInactivityPaused) {
      return InutilInactivityPausedScreen(
        user: user,
        inactiveDays: auth.inactiveDays,
        policyDays: auth.inactivityPolicyDays,
        onSignOut: () async {
          try {
            await ref.read(playerControllerProvider.notifier).stop();
          } catch (e) {
            debugPrint(
              'InutilAuthGate: no se pudo detener reproducción al cerrar sesión: $e',
            );
          }
          await InutilAuthService.instance.signOut();
        },
      );
    }

    // 5. Acceso autorizado: Administrador o usuario con licencia activa
    return widget.child;
  }
}

/// Pantalla completa de Autenticación Obligatoria (Login / Registro)
class InutilAuthScreen extends ConsumerStatefulWidget {
  const InutilAuthScreen({super.key});

  @override
  ConsumerState<InutilAuthScreen> createState() => _InutilAuthScreenState();
}

class _InutilAuthScreenState extends ConsumerState<InutilAuthScreen>
    with SingleTickerProviderStateMixin {
  bool _isRegister = false;
  bool _isLoading = false;
  bool _isGoogleLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;

  late final AnimationController _ambientCtrl;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    );
    if (!AppPlatform.isFlutterTest) {
      _ambientCtrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _ambientCtrl.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = ref.read(inutilAuthProvider);
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      setState(
        () => _errorMessage = 'Por favor ingresa tu correo y contraseña.',
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      if (_isRegister) {
        await auth.register(
          email: email,
          password: password,
          displayName: _displayNameController.text.trim(),
        );
      } else {
        await auth.signIn(email: email, password: password);
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _submitGoogle() async {
    setState(() {
      _isGoogleLoading = true;
      _errorMessage = null;
    });
    try {
      await ref.read(inutilAuthProvider).signInWithGoogle();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _isGoogleLoading = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final emailController = TextEditingController(text: _emailController.text);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InutilDesignSystem.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: InutilDesignSystem.borderSubtle),
        ),
        title: const Text(
          'Recuperar Contraseña',
          style: TextStyle(
            color: InutilDesignSystem.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ingresa tu correo registrado para recibir un enlace de restablecimiento:',
              style: TextStyle(
                color: InutilDesignSystem.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailController,
              style: const TextStyle(color: Colors.white),
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Correo Electrónico',
                labelStyle: TextStyle(color: Colors.white60),
                prefixIcon: Icon(Icons.email_outlined, color: Colors.white54),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Colors.white60),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              final email = emailController.text.trim();
              if (email.isNotEmpty) {
                await ref.read(inutilAuthProvider).sendPasswordReset(email);
                if (ctx.mounted) {
                  Navigator.of(ctx).pop();
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Enlace enviado a $email si está registrado.',
                      ),
                    ),
                  );
                }
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF2F2F2),
              foregroundColor: const Color(0xFF0A0A0A),
              elevation: 0,
            ),
            child: const Text('Enviar'),
          ),
        ],
      ),
    );
  }

  InputDecoration _buildInputDecoration({
    required String label,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.56),
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: const TextStyle(
        color: Color(0xFFF2F2F2),
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
      ),
      prefixIcon: Icon(
        icon,
        color: Colors.white.withValues(alpha: 0.54),
        size: 19,
      ),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: const Color(0xFF0D0E12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: Colors.white.withValues(alpha: 0.55),
          width: 1.35,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width > 700;
    const accentGlow = Color(0xFFD4B483);
    const coolGlow = Color(0xFF7B9BB8);

    return Scaffold(
      backgroundColor: const Color(0xFF08090C),
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            // Atmósfera editorial obsidian con halo cálido superior y reflejo frío inferior
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _ambientCtrl,
                  builder: (_, _) {
                    final breathe = _ambientCtrl.value;
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(0.0, -0.78 + breathe * 0.06),
                          radius: 1.05 + breathe * 0.08,
                          colors: [
                            accentGlow.withValues(alpha: 0.16 + breathe * 0.04),
                            const Color(0xFF14151B).withValues(alpha: 0.55),
                            const Color(0xFF08090C),
                          ],
                          stops: const [0.0, 0.48, 1.0],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              right: -120,
              bottom: -140,
              child: IgnorePointer(
                child: Container(
                  width: 340,
                  height: 340,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        coolGlow.withValues(alpha: 0.13),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),

            Positioned.fill(
              child: InutixSeasonalOverlay(
                key: const ValueKey('auth-seasonal-overlay'),
                theme: ref.watch(activeSeasonalThemeProvider),
                variant: SeasonalSurfaceVariant.authScreen,
              ),
            ),

            // Contenido centrado
            Positioned.fill(
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 28,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 36,
                      runSpacing: 28,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isDesktop ? 450 : 400,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Emblema orbital Obsidian Studio (idéntico al onboarding y tour)
                              AnimatedBuilder(
                                animation: _ambientCtrl,
                                builder: (_, child) {
                                  final scale = 0.97 + _ambientCtrl.value * 0.05;
                                  return SizedBox(
                                    width: 102,
                                    height: 102,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Transform.scale(
                                          scale: scale,
                                          child: Container(
                                            width: 98,
                                            height: 98,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: accentGlow.withValues(
                                                  alpha: 0.22 +
                                                      _ambientCtrl.value * 0.12,
                                                ),
                                                width: 1.2,
                                              ),
                                              gradient: RadialGradient(
                                                colors: [
                                                  accentGlow.withValues(
                                                    alpha: 0.14,
                                                  ),
                                                  Colors.transparent,
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        child!,
                                      ],
                                    ),
                                  );
                                },
                                child: Container(
                                  width: 78,
                                  height: 78,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xFF141519),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.22,
                                      ),
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.55,
                                        ),
                                        blurRadius: 24,
                                        offset: const Offset(0, 10),
                                      ),
                                    ],
                                  ),
                                  child: ClipOval(
                                    child: Image.asset(
                                      'assets/icons/inutil_icon.png',
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.album_rounded,
                                        size: 40,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                'INUTIX MUSIC',
                                style: TextStyle(
                                  fontSize: 27,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.6,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Audio Hi-Fi, Canvas en vivo y Salas sincronizadas',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.white.withValues(alpha: 0.62),
                                  letterSpacing: 0.2,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                alignment: WrapAlignment.center,
                                children: const [
                                  _AuthFeaturePill(
                                    icon: Icons.graphic_eq_rounded,
                                    label: 'Audio Studio',
                                  ),
                                  _AuthFeaturePill(
                                    icon: Icons.groups_rounded,
                                    label: 'Salas en Vivo',
                                  ),
                                  _AuthFeaturePill(
                                    icon: Icons.auto_awesome_rounded,
                                    label: 'Canvas 60fps',
                                  ),
                                ],
                              ),
                              const SizedBox(height: 24),

                              // Tarjeta Tonal Glass con borde especular superior
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(24),
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.white.withValues(alpha: 0.16),
                                      Colors.white.withValues(alpha: 0.05),
                                    ],
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.55,
                                      ),
                                      blurRadius: 34,
                                      offset: const Offset(0, 18),
                                    ),
                                  ],
                                ),
                                padding: const EdgeInsets.all(1.1),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    22,
                                    22,
                                    22,
                                    20,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF141519),
                                    borderRadius: BorderRadius.circular(23),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      // Selector de pestaña deslizante (Login / Registro)
                                      Container(
                                        height: 46,
                                        padding: const EdgeInsets.all(4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0C0D10),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.07,
                                            ),
                                          ),
                                        ),
                                        child: LayoutBuilder(
                                          builder: (context, constraints) {
                                            final pillW =
                                                constraints.maxWidth / 2;
                                            return Stack(
                                              children: [
                                                AnimatedAlign(
                                                  duration: const Duration(
                                                    milliseconds: 240,
                                                  ),
                                                  curve: Curves.easeOutCubic,
                                                  alignment: _isRegister
                                                      ? Alignment.centerRight
                                                      : Alignment.centerLeft,
                                                  child: Container(
                                                    width: pillW,
                                                    height: double.infinity,
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xFFF4F4F6,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      boxShadow: [
                                                        BoxShadow(
                                                          color: Colors.black
                                                              .withValues(
                                                                alpha: 0.25,
                                                              ),
                                                          blurRadius: 8,
                                                          offset: const Offset(
                                                            0,
                                                            2,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: GestureDetector(
                                                        behavior: HitTestBehavior
                                                            .opaque,
                                                        onTap: () {
                                                          if (!_isRegister) {
                                                            return;
                                                          }
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(() {
                                                            _isRegister = false;
                                                            _errorMessage =
                                                                null;
                                                          });
                                                        },
                                                        child: Center(
                                                          child:
                                                              AnimatedDefaultTextStyle(
                                                            duration:
                                                                const Duration(
                                                                  milliseconds:
                                                                      200,
                                                                ),
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              color: !_isRegister
                                                                  ? const Color(
                                                                      0xFF0A0A0C,
                                                                    )
                                                                  : Colors.white
                                                                      .withValues(
                                                                        alpha:
                                                                            0.62,
                                                                      ),
                                                            ),
                                                            child: const Text(
                                                              'Iniciar Sesión',
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: GestureDetector(
                                                        behavior: HitTestBehavior
                                                            .opaque,
                                                        onTap: () {
                                                          if (_isRegister) {
                                                            return;
                                                          }
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(() {
                                                            _isRegister = true;
                                                            _errorMessage =
                                                                null;
                                                          });
                                                        },
                                                        child: Center(
                                                          child:
                                                              AnimatedDefaultTextStyle(
                                                            duration:
                                                                const Duration(
                                                                  milliseconds:
                                                                      200,
                                                                ),
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              color: _isRegister
                                                                  ? const Color(
                                                                      0xFF0A0A0C,
                                                                    )
                                                                  : Colors.white
                                                                      .withValues(
                                                                        alpha:
                                                                            0.62,
                                                                      ),
                                                            ),
                                                            child: const Text(
                                                              'Crear Cuenta',
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(height: 20),

                                      // Banner de error animado
                                      AnimatedSize(
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        child: _errorMessage == null
                                            ? const SizedBox.shrink()
                                            : Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 16,
                                                ),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 14,
                                                        vertical: 11,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.red
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                    border: Border.all(
                                                      color: Colors.redAccent
                                                          .withValues(
                                                            alpha: 0.38,
                                                          ),
                                                    ),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      const Icon(
                                                        Icons
                                                            .error_outline_rounded,
                                                        color: Colors.redAccent,
                                                        size: 19,
                                                      ),
                                                      const SizedBox(width: 10),
                                                      Expanded(
                                                        child: Text(
                                                          _errorMessage!,
                                                          style:
                                                              const TextStyle(
                                                                color: Colors
                                                                    .redAccent,
                                                                fontSize: 12.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                      ),

                                      // Campo de Nombre con transición suave
                                      AnimatedSize(
                                        duration: const Duration(
                                          milliseconds: 240,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        child: !_isRegister
                                            ? const SizedBox.shrink()
                                            : Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 12,
                                                ),
                                                child: TextField(
                                                  controller:
                                                      _displayNameController,
                                                  textInputAction:
                                                      TextInputAction.next,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 14.5,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                  decoration:
                                                      _buildInputDecoration(
                                                        label:
                                                            'Tu Nombre o Alias',
                                                        icon: Icons
                                                            .person_outline_rounded,
                                                      ),
                                                ),
                                              ),
                                      ),

                                      // Campo Correo Electrónico
                                      TextField(
                                        controller: _emailController,
                                        textInputAction: TextInputAction.next,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        keyboardType:
                                            TextInputType.emailAddress,
                                        decoration: _buildInputDecoration(
                                          label: 'Correo Electrónico',
                                          icon: Icons.email_outlined,
                                        ),
                                      ),
                                      const SizedBox(height: 12),

                                      // Campo Contraseña con toggle de visibilidad
                                      TextField(
                                        controller: _passwordController,
                                        textInputAction: TextInputAction.done,
                                        onSubmitted: (_) {
                                          if (!_isLoading &&
                                              !_isGoogleLoading) {
                                            unawaited(_submit());
                                          }
                                        },
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        obscureText: _obscurePassword,
                                        decoration: _buildInputDecoration(
                                          label: 'Contraseña',
                                          icon: Icons.lock_outline_rounded,
                                          suffixIcon: IconButton(
                                            tooltip: _obscurePassword
                                                ? 'Mostrar contraseña'
                                                : 'Ocultar contraseña',
                                            onPressed: () {
                                              HapticFeedback.selectionClick();
                                              setState(
                                                () => _obscurePassword =
                                                    !_obscurePassword,
                                              );
                                            },
                                            icon: Icon(
                                              _obscurePassword
                                                  ? Icons.visibility_outlined
                                                  : Icons
                                                      .visibility_off_outlined,
                                              color: Colors.white.withValues(
                                                alpha: 0.48,
                                              ),
                                              size: 19,
                                            ),
                                          ),
                                        ),
                                      ),

                                      if (!_isRegister) ...[
                                        const SizedBox(height: 10),
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton(
                                            onPressed:
                                                _showForgotPasswordDialog,
                                            style: TextButton.styleFrom(
                                              padding: EdgeInsets.zero,
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            child: Text(
                                              '¿Olvidaste tu contraseña?',
                                              style: TextStyle(
                                                color: Colors.white.withValues(
                                                  alpha: 0.72,
                                                ),
                                                fontSize: 12.2,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 18),

                                      // Botón Principal de Envío
                                      SizedBox(
                                        height: 50,
                                        child: ElevatedButton(
                                          onPressed:
                                              (_isLoading || _isGoogleLoading)
                                              ? null
                                              : _submit,
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(
                                              0xFFF4F4F6,
                                            ),
                                            foregroundColor: const Color(
                                              0xFF0A0A0C,
                                            ),
                                            disabledBackgroundColor: Colors
                                                .white
                                                .withValues(alpha: 0.22),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            elevation: 0,
                                          ),
                                          child: _isLoading
                                              ? const SizedBox.square(
                                                  dimension: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2.2,
                                                        color: Color(
                                                          0xFF0A0A0C,
                                                        ),
                                                      ),
                                                )
                                              : Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Text(
                                                      _isRegister
                                                          ? 'Crear Cuenta y Empezar'
                                                          : 'Acceder a Inutix Music',
                                                      style: const TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        letterSpacing: 0.1,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    const Icon(
                                                      Icons
                                                          .arrow_forward_rounded,
                                                      size: 18,
                                                    ),
                                                  ],
                                                ),
                                        ),
                                      ),
                                      const SizedBox(height: 16),

                                      // Separador editorial
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Divider(
                                              color: Colors.white.withValues(
                                                alpha: 0.10,
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            child: Text(
                                              'o continúa con',
                                              style: TextStyle(
                                                color: Colors.white.withValues(
                                                  alpha: 0.46,
                                                ),
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Divider(
                                              color: Colors.white.withValues(
                                                alpha: 0.10,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 14),

                                      // Botón Continuar con Google con icono vectorial real
                                      SizedBox(
                                        height: 48,
                                        child: OutlinedButton(
                                          onPressed:
                                              (_isLoading || _isGoogleLoading)
                                              ? null
                                              : _submitGoogle,
                                          style: OutlinedButton.styleFrom(
                                            backgroundColor: const Color(
                                              0xFF1D1F25,
                                            ),
                                            foregroundColor: Colors.white,
                                            side: BorderSide(
                                              color: Colors.white.withValues(
                                                alpha: 0.14,
                                              ),
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                          ),
                                          child: _isGoogleLoading
                                              ? const SizedBox.square(
                                                  dimension: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2.2,
                                                        color: Colors.white,
                                                      ),
                                                )
                                              : Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Container(
                                                      width: 24,
                                                      height: 24,
                                                      decoration:
                                                          const BoxDecoration(
                                                            shape:
                                                                BoxShape.circle,
                                                            color: Colors.white,
                                                          ),
                                                      padding:
                                                          const EdgeInsets.all(
                                                            4.5,
                                                          ),
                                                      child: CustomPaint(
                                                        painter:
                                                            _GoogleLogoPainter(),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    const Text(
                                                      'Continuar con Google',
                                                      style: TextStyle(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        letterSpacing: 0.1,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),

                              // Aviso informativo compacto
                              Text(
                                'Al entrar configurarás tus gustos musicales y un recorrido interactivo en vivo. Requiere cuenta con vigencia activa.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.44),
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Inicio de sesión por QR desde el celular (solo escritorio).
                        if (MusicQrLoginPanel.isSupportedPlatform)
                          const MusicQrLoginPanel(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuthFeaturePill extends StatelessWidget {
  const _AuthFeaturePill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: const Color(0xFFD4B483)),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.80),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Dibuja la marca «G» de 4 colores sin assets externos ni rasterización borrosa.
class _GoogleLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    final strokeW = radius * 0.40;
    final rect = Rect.fromCircle(center: center, radius: radius - strokeW / 2);

    Paint arcPaint(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.butt;

    // Rojo superior
    canvas.drawArc(rect, -math.pi * 0.78, math.pi * 0.56, false, arcPaint(const Color(0xFFEA4335)));
    // Amarillo izquierda
    canvas.drawArc(rect, math.pi * 0.78, math.pi * 0.44, false, arcPaint(const Color(0xFFFBBC05)));
    // Verde inferior
    canvas.drawArc(rect, math.pi * 0.22, math.pi * 0.56, false, arcPaint(const Color(0xFF34A853)));
    // Azul derecha
    canvas.drawArc(rect, -math.pi * 0.02, math.pi * 0.26, false, arcPaint(const Color(0xFF4285F4)));

    // Barra horizontal azul de la G
    canvas.drawLine(
      Offset(center.dx - strokeW * 0.05, center.dy),
      Offset(size.width - strokeW * 0.12, center.dy),
      Paint()
        ..color = const Color(0xFF4285F4)
        ..strokeWidth = strokeW * 0.92
        ..strokeCap = StrokeCap.butt,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Pantalla mostrada cuando la cuenta está inactiva o su vigencia ha expirado
class InutilLicenseExpiredScreen extends ConsumerStatefulWidget {
  const InutilLicenseExpiredScreen({
    super.key,
    required this.user,
    this.reason,
  });

  final InutilUser user;

  /// Motivo específico de bloqueo (sesión expulsada por otro teléfono, límite
  /// de cambios mensuales, cuenta eliminada...). Si es nulo se decide según el
  /// estado de la licencia.
  final String? reason;

  @override
  ConsumerState<InutilLicenseExpiredScreen> createState() =>
      _InutilLicenseExpiredScreenState();
}

class _InutilLicenseExpiredScreenState
    extends ConsumerState<InutilLicenseExpiredScreen> {
  bool _isChecking = false;

  Future<void> _checkStatus() async {
    setState(() => _isChecking = true);
    await InutilAuthService.instance.refreshCurrentUserProfile();
    if (mounted) {
      setState(() => _isChecking = false);
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Sin fecha registrada';
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final year = dt.year;
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day/$month/$year $hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final isSuspended = !user.isActive && user.status != 'pending';
    final isPending = user.status == 'pending' && !user.isAdmin;
    final reason = widget.reason;

    final String title;
    final String message;
    if (reason != null && reason.isNotEmpty) {
      title = 'SESIÓN BLOQUEADA';
      message = reason;
    } else if (isPending) {
      title = 'CUENTA PENDIENTE';
      message =
          'Tu cuenta ya está registrada, pero el Administrador aún no te ha '
          'concedido vigencia. En cuanto la active podrás reproducir.';
    } else if (isSuspended) {
      title = 'CUENTA SUSPENDIDA';
      message =
          'Tu cuenta ha sido desactivada temporalmente por el Administrador.';
    } else {
      title = 'LICENCIA VENCIDA';
      message =
          'Tu periodo de vigencia en Inutix Music ha caducado. Es necesario '
          'que el Administrador renueve tu licencia para continuar escuchando '
          'música.';
    }

    return Scaffold(
      backgroundColor: InutilDesignSystem.surfaceDark,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Ícono de Bloqueo con glow
                Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.red.withValues(alpha: 0.15),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.5),
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.redAccent.withValues(alpha: 0.3),
                        blurRadius: 30,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.lock_clock_rounded,
                    size: 46,
                    color: Colors.redAccent,
                  ),
                ),
                const SizedBox(height: 24),

                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                    color: Colors.redAccent,
                  ),
                ),
                const SizedBox(height: 10),

                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: InutilDesignSystem.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 28),

                // Tarjeta de información del usuario
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: InutilDesignSystem.surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: InutilDesignSystem.borderSubtle),
                  ),
                  child: Column(
                    children: [
                      _buildInfoRow(
                        'Usuario',
                        user.displayName.isNotEmpty
                            ? user.displayName
                            : user.email.split('@').first,
                      ),
                      const Divider(color: Colors.white12, height: 20),
                      _buildInfoRow('Correo', user.email),
                      const Divider(color: Colors.white12, height: 20),
                      _buildInfoRow('ID Cuenta', user.uid),
                      if (!isPending && user.accountExpiresAt != null) ...[
                        const Divider(color: Colors.white12, height: 20),
                        _buildInfoRow(
                          'Vencimiento',
                          _formatDate(user.accountExpiresAt),
                        ),
                      ],
                      const Divider(color: Colors.white12, height: 20),
                      _buildInfoRow(
                        'Estado',
                        reason != null && reason.isNotEmpty
                            ? 'Sesión bloqueada'
                            : isPending
                            ? 'Pendiente de aprobación'
                            : isSuspended
                            ? 'Suspendida'
                            : 'Expirada',
                        color: Colors.redAccent,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),

                // Botones de acción
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isChecking ? null : _checkStatus,
                        icon: _isChecking
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF0A0A0A),
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Comprobar Estado'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFF2F2F2),
                          foregroundColor: const Color(0xFF0A0A0A),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await ref.read(playerControllerProvider.notifier).stop();
                    } catch (e) {
                      debugPrint(
                        'InutilAuthGate: no se pudo detener reproducción al cerrar sesión: $e',
                      );
                    }
                    await InutilAuthService.instance.signOut();
                  },
                  icon: const Icon(
                    Icons.logout_rounded,
                    size: 16,
                    color: Colors.white70,
                  ),
                  label: const Text(
                    'Cerrar Sesión e Ingresar con otra Cuenta',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Nota de contacto
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.amberAccent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: Colors.amberAccent,
                        size: 18,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Ponte en contacto con César (Administrador) proporcionando tu correo o ID para activar tu licencia de acceso.',
                          style: TextStyle(
                            color: Colors.amberAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            color: InutilDesignSystem.textSecondary,
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color ?? InutilDesignSystem.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// Bloqueo no descartable ante manipulación o re-firma del paquete en release.
class _InutixIntegrityBlockedScreen extends StatelessWidget {
  const _InutixIntegrityBlockedScreen({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF08090C),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: const Color(0x26FF453A),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0x66FF453A)),
                      ),
                      child: const Icon(
                        Icons.verified_user_outlined,
                        color: Color(0xFFFF6961),
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Verificación de integridad requerida',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 22),
                    FilledButton.icon(
                      onPressed: () {
                        unawaited(
                          InutixSecurityGuard.instance.refreshIntegrityCheck(
                            force: true,
                          ),
                        );
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Reintentar verificación'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
