import Flutter
import UIKit
import AuthenticationServices
import CryptoKit
import ImageIO

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var pickerSession: ASWebAuthenticationSession?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // UIScene에서는 앱 시작 시 window가 아직 만들어지지 않을 수 있습니다.
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerAppChannels(engineBridge.applicationRegistrar.messenger())
  }

  private func registerAppChannels(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "memorize_me/app_settings", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "openAppSettings" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
          result(false)
          return
        }
        UIApplication.shared.open(url) { result($0) }
      }

    FlutterMethodChannel(name: "memorize_me/study_haptics", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "play" else {
          result(FlutterMethodNotImplemented)
          return
        }
        // iOS의 시스템 피드백을 사용해 기기 설정과 학습 동작의 의미를 유지합니다.
        switch (call.arguments as? [String: String])?["effect"] {
        case "cardFlip":
          UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case "knownOrCorrect":
          UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "unknownOrIncorrect":
          UINotificationFeedbackGenerator().notificationOccurred(.error)
        default:
          result(false)
          return
        }
        result(true)
      }

    FlutterMethodChannel(name: "memorize_me/google_picker", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "pickSpreadsheet", let self = self else {
          result(FlutterMethodNotImplemented)
          return
        }
        self.pickSpreadsheet(email: (call.arguments as? [String: String])?["accountEmail"], result: result)
      }

    FlutterMethodChannel(name: "memorize_me/photo_import", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "decodeHeif",
              let path = (call.arguments as? [String: String])?["path"] else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          // iPhone 원본 사진의 방향을 적용한 뒤 기존 JPEG 처리로 넘깁니다.
          let jpeg = Self.decodeHeif(path)
          DispatchQueue.main.async {
            result(jpeg.map { FlutterStandardTypedData(bytes: $0) })
          }
        }
      }
  }

  private static func decodeHeif(_ path: String) -> Data? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let type = CGImageSourceGetType(source),
          ["public.heic", "public.heif"].contains(type as String),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3200
          ] as CFDictionary) else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.95)
  }

  private func pickSpreadsheet(email: String?, result: @escaping FlutterResult) {
    guard pickerSession == nil else {
      result(FlutterError(code: "picker_busy", message: "이미 Google Drive 선택 중입니다.", details: nil))
      return
    }
    guard let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
          clientID.hasSuffix(".apps.googleusercontent.com"),
          let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
          let scheme = types.compactMap({ $0["CFBundleURLSchemes"] as? [String] })
            .flatMap({ $0 }).first(where: { $0 == clientID.split(separator: ".").reversed().joined(separator: ".") }) else {
      result(FlutterError(code: "picker_config", message: "iOS Google OAuth 설정을 확인해주세요.", details: nil))
      return
    }
    let redirect = "\(scheme):/oauth2redirect"
    let state = UUID().uuidString
    // 콜백 탈취를 막기 위해 매 요청에 state와 PKCE를 새로 만듭니다.
    let verifier = UUID().uuidString + UUID().uuidString
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    var authorization = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    var parameters = [
      "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
      "scope": "https://www.googleapis.com/auth/drive.file", "prompt": "consent",
      "trigger_onepick": "true", "mimetypes": "application/vnd.google-apps.spreadsheet",
      "state": state, "code_challenge": challenge, "code_challenge_method": "S256"
    ]
    if let email = email, !email.isEmpty { parameters["login_hint"] = email }
    authorization.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }

    let session = ASWebAuthenticationSession(url: authorization.url!, callbackURLScheme: scheme) {
      [weak self] callback, error in
      DispatchQueue.main.async {
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
          self?.finishPicker(result, nil)
          return
        }
        let url = callback.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let values = url?.queryItems ?? []
        func value(_ name: String) -> String? {
          values.first(where: { $0.name == name })?.value
        }
        guard url?.scheme == scheme, url?.host == nil, url?.path == "/oauth2redirect",
              value("state") == state else {
          self?.failPicker(result)
          return
        }
        if value("error") == "access_denied" {
          self?.finishPicker(result, nil)
          return
        }
        guard let code = value("code"), !code.isEmpty, value("error") == nil,
              let fileID = value("picked_file_ids")?.split(separator: ",").first else {
          self?.failPicker(result)
          return
        }
        self?.exchangePickerCode(
          code, clientID: clientID, redirect: redirect, verifier: verifier,
          fileID: String(fileID), result: result
        )
      }
    }
    session.presentationContextProvider = self
    pickerSession = session
    if !session.start() { failPicker(result) }
  }

  private func exchangePickerCode(
    _ code: String, clientID: String, redirect: String, verifier: String,
    fileID: String, result: @escaping FlutterResult
  ) {
    var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
    request.httpMethod = "POST"
    request.timeoutInterval = 30
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    var form = URLComponents()
    form.queryItems = [
      URLQueryItem(name: "code", value: code),
      URLQueryItem(name: "client_id", value: clientID),
      URLQueryItem(name: "redirect_uri", value: redirect),
      URLQueryItem(name: "code_verifier", value: verifier),
      URLQueryItem(name: "grant_type", value: "authorization_code")
    ]
    request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
    URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
      let body = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
      DispatchQueue.main.async {
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let token = body?["access_token"] as? String, !token.isEmpty else {
          self?.failPicker(result)
          return
        }
        self?.finishPicker(result, ["id": fileID, "name": "Google Sheets", "accessToken": token])
      }
    }.resume()
  }

  private func failPicker(_ result: FlutterResult) {
    finishPicker(result, FlutterError(
      code: "picker_authorization_failed",
      message: "Google Drive에서 선택한 파일의 권한을 확인하지 못했습니다. 다시 시도해주세요.",
      details: nil
    ))
  }

  private func finishPicker(_ result: FlutterResult, _ value: Any?) {
    guard pickerSession != nil else { return }
    pickerSession = nil
    result(value)
  }
}

extension AppDelegate: ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    return UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow } ?? ASPresentationAnchor()
  }
}
