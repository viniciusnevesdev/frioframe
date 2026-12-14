import SwiftUI
import UIKit
@main struct FrioFrameApp: App {
 var body: some Scene { WindowGroup { CameraRoot().ignoresSafeArea().preferredColorScheme(.dark) } }
}
struct CameraRoot: UIViewControllerRepresentable {
 func makeUIViewController(context: Context) -> CameraScreen { CameraScreen() }
 func updateUIViewController(_ uiViewController: CameraScreen, context: Context) {}
}
