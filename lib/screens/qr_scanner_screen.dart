// import 'package:flutter/material.dart';
// import 'package:mobile_scanner/mobile_scanner.dart';
// import 'package:provider/provider.dart';
// import '../providers/event_provider.dart';
// import '../theme/app_theme.dart';
// import 'attendee_details_screen.dart';

// class QrScannerScreen extends StatefulWidget {
//   final String eventId;
//   const QrScannerScreen({super.key, required this.eventId});

//   @override
//   State<QrScannerScreen> createState() => _QrScannerScreenState();
// }

// class _QrScannerScreenState extends State<QrScannerScreen> {
//   final MobileScannerController _controller = MobileScannerController(
//     detectionSpeed: DetectionSpeed.noDuplicates,
//   );
//   bool _handled = false;

//   @override
//   void dispose() {
//     _controller.dispose();
//     super.dispose();
//   }

//   void _onDetect(BarcodeCapture capture) {
//     if (_handled) return;
//     final code = capture.barcodes.firstOrNull?.rawValue;
//     if (code == null) return;
//     _handled = true;

//     final attendee = context.read<EventProvider>().lookupByQr(code);

//     Navigator.of(context)
//         .push(
//       MaterialPageRoute(
//         builder: (_) => AttendeeDetailsScreen(
//           eventId: widget.eventId,
//           scannedCode: code,
//           attendee: attendee,
//         ),
//       ),
//     )
//         .then((_) {
//       // Allow scanning again once we return from the details screen.
//       if (mounted) setState(() => _handled = false);
//     });
//   }

//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       backgroundColor: Colors.black,
//       appBar: AppBar(
//         backgroundColor: Colors.black,
//         foregroundColor: Colors.white,
//         title: const Text('Scan Ticket QR', style: TextStyle(color: Colors.white)),
//         actions: [
//           IconButton(
//             icon: const Icon(Icons.flash_on),
//             onPressed: () => _controller.toggleTorch(),
//           ),
//           IconButton(
//             icon: const Icon(Icons.cameraswitch),
//             onPressed: () => _controller.switchCamera(),
//           ),
//         ],
//       ),
//       body: Stack(
//         fit: StackFit.expand,
//         children: [
//           MobileScanner(
//             controller: _controller,
//             onDetect: _onDetect,
//           ),
//           // Dim overlay with a cut-out scan frame.
//           IgnorePointer(
//             child: Center(
//               child: Container(
//                 width: 260,
//                 height: 260,
//                 decoration: BoxDecoration(
//                   border: Border.all(color: AppColors.gold, width: 3),
//                   borderRadius: BorderRadius.circular(20),
//                 ),
//               ),
//             ),
//           ),
//           Positioned(
//             bottom: 40,
//             left: 24,
//             right: 24,
//             child: Text(
//               'Align the QR code on the ticket within the frame',
//               textAlign: TextAlign.center,
//               style: TextStyle(
//                 color: Colors.white.withValues(alpha: 0.85),
//                 fontSize: 14,
//               ),
//             ),
//           ),
//         ],
//       ),
//     );
//   }
// }

// extension _FirstOrNull<T> on List<T> {
//   T? get firstOrNull => isEmpty ? null : first;
// }



import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../providers/event_provider.dart';
import '../theme/app_theme.dart';
import 'attendee_details_screen.dart';

class QrScannerScreen extends StatefulWidget {
  final String eventId;
  const QrScannerScreen({super.key, required this.eventId});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen>
    with WidgetsBindingObserver {
  // Same channel mobile_scanner uses internally. Used only to force-stop a
  // native camera session the Dart controller has lost track of.
  static const MethodChannel _nativeScannerChannel =
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method');

  // autoStart is off so this screen is the only place that calls start().
  // With autoStart on, the MobileScanner widget also calls start() itself,
  // and the two calls could overlap.
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    autoStart: false,
  );
  bool _handled = false;
  bool _looking = false;
  bool _detailsOpen = false;
  Future<void> _cameraOps = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_startScanner());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // The widget doesn't stop the camera when autoStart is off, so stop it
    // here. Queued behind any in-progress start so the camera isn't left
    // running natively, and the controller is disposed only after that.
    final controller = _controller;
    unawaited(_stopScanner().whenComplete(controller.dispose));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The MobileScanner widget skips lifecycle handling when given an
    // external controller, so handle it here.
    switch (state) {
      case AppLifecycleState.resumed:
        if (!_detailsOpen) unawaited(_startScanner());
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        unawaited(_stopScanner());
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Runs camera start/stop operations one at a time, in the order they were
  /// requested, so start() is never called while another start or stop is
  /// still running (e.g. while the permission dialog causes lifecycle
  /// changes during the first start).
  Future<void> _enqueue(Future<void> Function() task) {
    return _cameraOps = _cameraOps.then((_) => task()).catchError(
      (Object e) => debugPrint('MobileScanner: camera operation failed: $e'),
    );
  }

  Future<void> _startScanner() => _enqueue(_doStart);

  Future<void> _stopScanner() => _enqueue(_controller.stop);

  Future<void> _doStart() async {
    if (!mounted || _controller.value.isRunning) return;
    await _controller.start();

    final error = _controller.value.error;
    final alreadyStarted = error != null &&
        error.errorCode == MobileScannerErrorCode.genericError &&
        (error.errorDetails?.message ?? '').contains('already started');
    if (!alreadyStarted || !mounted) return;

    // The native camera is still running from an earlier session (e.g. after
    // a hot restart or a previous scanner screen), but the Dart controller
    // thinks it's stopped, so controller.stop() would do nothing. Stop it
    // natively, then try once more.
    debugPrint('MobileScanner: native camera already running, restarting it.');
    try {
      await _nativeScannerChannel.invokeMethod<void>('stop');
    } on PlatformException catch (e) {
      debugPrint('MobileScanner: native stop failed: ${e.message}');
    }
    if (mounted) await _controller.start();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || _looking) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code == null) return;
    debugPrint('QR raw value scanned: $code');
    _handled = true;
    // Ticket QRs encode "unique_number|name|mobile|attending_for" — the
    // scan API only wants the unique number (the Devotee.uniqueNumber
    // field in scan_model.dart), not the whole pipe-delimited string.
    final uniqueNumber = code.split('|').first.trim();
    _lookup(uniqueNumber);
  }

  Future<void> _lookup(String code) async {
    setState(() => _looking = true);

    final provider = context.read<EventProvider>();
    final scan = await provider.getScan(code);

    if (!mounted) return;
    setState(() => _looking = false);

    if (scan == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(provider.scanErrorMessage ?? 'Ticket not recognized.'),
          backgroundColor: AppColors.rust,
        ),
      );
      // Allow scanning again after the error is shown.
      _handled = false;
      return;
    }

    // Stop the camera while the details screen is on top. Leaving it running
    // underneath a pushed route is what produces the native "Called start()
    // while already started" errors and leaves the scanner stuck afterwards.
    _detailsOpen = true;
    await _stopScanner();
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AttendeeDetailsScreen(
          eventId: widget.eventId,
          scan: scan,
        ),
      ),
    );

    _detailsOpen = false;
    if (!mounted) return;
    await _startScanner();
    if (!mounted) return;
    setState(() => _handled = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan Ticket QR', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on),
            onPressed: () => _controller.toggleTorch(),
          ),
          IconButton(
            icon: const Icon(Icons.cameraswitch),
            onPressed: () => _controller.switchCamera(),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error, child) {
              debugPrint(
                'MobileScanner error: ${error.errorCode.name} - ${error.errorDetails?.message}',
              );
              final isPermissionDenied =
                  error.errorCode == MobileScannerErrorCode.permissionDenied;
              return ColoredBox(
                color: Colors.black,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.videocam_off, color: Colors.white, size: 48),
                        const SizedBox(height: 12),
                        Text(
                          isPermissionDenied
                              ? 'Camera permission was denied. Enable it in system settings to scan tickets.'
                              : 'Could not start the camera (${error.errorCode.name}).',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () => _startScanner(),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.gold, width: 3),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          if (_looking)
            Container(
              color: Colors.black.withValues(alpha: 0.55),
              child: const Center(
                child: CircularProgressIndicator(color: AppColors.gold),
              ),
            ),
          Positioned(
            bottom: 40,
            left: 24,
            right: 24,
            child: Text(
              _looking
                  ? 'Looking up ticket...'
                  : 'Align the QR code on the ticket within the frame',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}