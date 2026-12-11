@preconcurrency import Flutter
import os.log

/// Bridges Flutter ↔ iOS share sheet via a MethodChannel.
///
/// Presents `UIActivityViewController` when Flutter calls `share`.
@MainActor
class ShareChannel {
    static let channelName = "com.carpecarb/share"

    private let channel: FlutterMethodChannel
    private let logger = Logger(subsystem: "com.carpecarb", category: "ShareChannel")

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            MainActor.assumeIsolated {
                self?.handle(call, result: result)
            }
        }
        logger.info("ShareChannel initialized on channel '\(Self.channelName)'")
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let method = call.method
        logger.debug("Method call received: '\(method)'")

        switch method {
        case "share":
            handleShare(arguments: call.arguments, result: result)
        default:
            logger.warning("Unknown method called: '\(method)'")
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Share

    private func handleShare(arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let text = args["text"] as? String else {
            logger.error("share: missing or invalid text argument")
            result(FlutterError(code: "INVALID_ARGUMENT",
                                message: "text is required",
                                details: nil))
            return
        }

        guard let rootVC = UIApplication.shared
                .connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)?
                .rootViewController else {
            logger.error("share: no root view controller")
            result(FlutterError(code: "NO_VIEW_CONTROLLER",
                                message: "Could not find root view controller",
                                details: nil))
            return
        }

        let activityVC = UIActivityViewController(
            activityItems: [text],
            applicationActivities: nil
        )

        // Required for iPad — without sourceView the share sheet crashes.
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = rootVC.view
            popover.sourceRect = CGRect(
                x: rootVC.view.bounds.midX,
                y: rootVC.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }

        rootVC.present(activityVC, animated: true)
        logger.info("share: presented share sheet")
        result(nil)
    }
}
