//
//  TabView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI

struct LCTabView: View {
    @State var errorShow = false
    @State var crashReportShow = false
    @State var errorInfo = ""
    
    @EnvironmentObject var sharedModel : SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State var shouldToggleMainWindowOpen = false
    // SideStore shell: true once this launch has something to do in LiveContainer's own interface
    @State var scStayInUI = false
    // SideStore shell: plain screen shown while this interface is only a stop on the way to an app
    // (Home Screen icon, OPEN in SideStore) or to SideStore itself, so the app list never flashes by.
    @State var scCover = UserDefaults.sideStoreExist()
    @Environment(\.scenePhase) var scenePhase
    @StateObject var downloadHelper = DownloadHelper()

    let pub = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
    
    var body: some View {
        TabView(selection: $sharedModel.selectedTab) {
            if DataManager.shared.model.multiLCStatus != 2 {
                LCSourcesView()
                    .tabItem {
                        Label("lc.tabView.sources".loc, systemImage: "books.vertical")
                    }
                    .tag(LCTabIdentifier.sources)
            }
            LCAppListView()
                .tabItem {
                    Label("lc.tabView.apps".loc, systemImage: "square.stack.3d.up.fill")
                }
                .tag(LCTabIdentifier.apps)
            if DataManager.shared.model.multiLCStatus != 2 {
                LCTweaksView()
                    .tabItem{
                        Label("lc.tabView.tweaks".loc, systemImage: "wrench.and.screwdriver")
                    }
                    .tag(LCTabIdentifier.tweaks)
            }
            
            LCSettingsView()
                .tabItem {
                    Label("lc.tabView.settings".loc, systemImage: "gearshape.fill")
                }
                .tag(LCTabIdentifier.settings)
        }
        .downloadAlert(helper: downloadHelper)
        .environmentObject(downloadHelper)
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .sheet(isPresented: $crashReportShow) {
            NavigationView {
                ScrollView {
                    Text(errorInfo)
                        .font(.system(size: 12).monospaced())
                        .fixedSize(horizontal: false, vertical: false)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if #available(iOS 16.0, *) {
                            if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
                                ShareLink(item: log)
                            } else {
                                ShareLink(item: errorInfo)
                            }
                        } else {
                            Button("lc.common.copy".loc) {
                                copyError()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("lc.common.ok".loc, action: {
                            crashReportShow = false
                        })
                    }
                }
                .navigationTitle("lc.common.error".loc)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            closeDuplicatedWindow()
            checkLastLaunchError()
            checkTeamId()
            checkAndSaveBundleId()
            checkGetTaskAllow()
            checkPrivateContainerBookmark()
            scHandleStartup()
        }
        .onReceive(pub) { out in
            if let scene1 = sceneDelegate.window?.windowScene, let scene2 = out.object as? UIWindowScene, scene1 == scene2 {
                if shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
        .onOpenURL { url in
            scStayInUI = true
            if url.host?.lowercased() != "livecontainer-launch" {
                scCover = false
            }
            dispatchURL(url: url)
        }
        .overlay {
            if scCover {
                Color.black.ignoresSafeArea()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SCMultitaskAppStarted"))) { _ in
            // the app runs in a window of this interface: nothing left to hide
            scStayInUI = true
            scCover = false
        }
    }
    
    func dispatchURL(url: URL) {
        repeat {
            if url.isFileURL {
                sharedModel.selectedTab = .apps
                break
            }
            if url.scheme?.lowercased() == "sidestore" {
                sharedModel.selectedTab = .apps
                break
            }
            
            guard let host = url.host?.lowercased() else {
                return
            }
            
            switch host {
            case "livecontainer-launch", "install", "open-web-page", "open-url", "sc-webclip":
                sharedModel.selectedTab = .apps
            case "certificate":
                sharedModel.selectedTab = .settings
            case "source":
                sharedModel.selectedTab = .sources
            default:
                return
            }
            
        } while(false)

        sharedModel.deepLink = url
    }
    
    // SideStore shell: SideStore is the front end of this app.
    // - SideStore can hand over a task (install, launch, Home Screen icon) through "SCPendingDeepLink".
    // - "SCStayInUI" is set by SideStore's escape button to show LiveContainer's own interface once.
    // - Otherwise, when the app was opened normally (no URL, no error to show), switch to SideStore.
    // SideStore shell: LiveContainer signs the apps it runs with SideStore's certificate.
    // Pick it up automatically (same keychain item as "Import Certificate from SideStore"),
    // also when SideStore got a new certificate since last time.
    func scSyncSideStoreCertificate() {
        guard UserDefaults.sideStoreExist() else { return }
        
        func readKeychain(_ account: String) -> Data? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecAttrService as String: "com.kdt.livecontainer",
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
            return item as? Data
        }
        
        guard let certificateData = readKeychain("signingCertificate") else { return }
        
        let groupDefaults = LCUtils.appGroupUserDefault
        if groupDefaults.data(forKey: "LCCertificateData") == certificateData,
           groupDefaults.object(forKey: "LCCertificatePassword") != nil {
            return
        }
        
        let password = readKeychain("signingCertificatePassword").flatMap { String(data: $0, encoding: .utf8) } ?? ""
        groupDefaults.set(certificateData, forKey: "LCCertificateData")
        groupDefaults.set(password, forKey: "LCCertificatePassword")
        groupDefaults.set(NSDate.now, forKey: "LCCertificateUpdateDate")
    }

    // SideStore shell: by default, apps run inside this app without restarting it (multitask mode),
    // full screen, with the window bar and the dock out of sight. Applied once; every setting can
    // still be changed afterwards in LiveContainer's settings.
    func scApplyImmersiveDefaults() {
        guard UserDefaults.sideStoreExist() else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "SCImmersiveDefaultsApplied") else { return }
        defaults.set(true, forKey: "SCImmersiveDefaultsApplied")
        defaults.set(true, forKey: "LCLaunchInMultitaskMode")
        defaults.set(true, forKey: "LCLaunchMultitaskMaximized")
        LCUtils.appGroupUserDefault.set(true, forKey: "LCHideCollapsedDock")
        LCUtils.appGroupUserDefault.set(true, forKey: "LCMaxOneAppOnStage")
    }
    
    /// Second set of defaults, applied once on top of the first one: an app iOS stopped in the background
    /// is opened again by itself instead of showing "This app has been terminated".
    func scApplyRelaunchDefaults() {
        guard UserDefaults.sideStoreExist() else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "SCRelaunchDefaultsApplied") else { return }
        defaults.set(true, forKey: "SCRelaunchDefaultsApplied")
        LCUtils.appGroupUserDefault.set(true, forKey: "LCSkipTerminatedScreen")
        LCUtils.appGroupUserDefault.set(true, forKey: "LCRestartTerminatedApp")
    }

    func scHandleStartup() {
        scApplyImmersiveDefaults()
        scApplyRelaunchDefaults()
        scSyncSideStoreCertificate()
        if crashReportShow || errorShow {
            scCover = false
        }
        let defaults = UserDefaults.standard
        if let pending = defaults.string(forKey: "SCPendingDeepLink") {
            defaults.removeObject(forKey: "SCPendingDeepLink")
            if let url = URL(string: pending) {
                scStayInUI = true
                if url.host?.lowercased() != "livecontainer-launch" {
                    scCover = false
                }
                dispatchURL(url: url)
                return
            }
        }
        if defaults.bool(forKey: "SCStayInUI") {
            defaults.removeObject(forKey: "SCStayInUI")
            scStayInUI = true
            scCover = false
            return
        }
        guard UserDefaults.sideStoreExist(), !defaults.bool(forKey: "SCDisableAutoSideStore") else {
            scCover = false
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if crashReportShow || errorShow {
                // there is something to read here
                scCover = false
                return
            }
            // an app is being launched from its Home Screen icon: keep the plain screen until it opens
            guard !scStayInUI else { return }
            guard UIApplication.shared.applicationState == .active else {
                scCover = false
                return
            }
            LCUtils.openSideStore()
        }
        // Never leave the interface hidden if the hand-over did not happen (e.g. the app failed to launch).
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            scCover = false
        }
    }

    func closeDuplicatedWindow() {
        if let session = sceneDelegate.window?.windowScene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
        }
        DataManager.shared.model.mainWindowOpened = true
    }
    
    func checkLastLaunchError() {
        var errorStr = UserDefaults.standard.string(forKey: "error")
        
        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }
        
        guard let errorStr else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "error")
        errorInfo = errorStr
        crashReportShow = true
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func checkTeamId() {
        if let certificateTeamId = UserDefaults.standard.string(forKey: "LCCertificateTeamId") {
            if DataManager.shared.model.multiLCStatus != 2 {
                return
            }
            
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if certificateTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
            return
        }
        
        guard let currentTeamId = LCSharedUtils.teamIdentifier() else {
            print("Failed to determine team id.")
            return
        }
        
        if DataManager.shared.model.multiLCStatus == 2 {
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if currentTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
        }
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
    }
    
    func checkAndSaveBundleId() {
        if DataManager.shared.model.multiLCStatus == 2 {
            let scheme = UserDefaults.lcAppUrlScheme() ?? ""
            LCUtils.appGroupUserDefault.set(Bundle.main.bundleIdentifier, forKey: "LCBundleID.\(scheme)")
        }
        
        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") {
            return
        }
        
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil), let appIdentifier = value.takeRetainedValue() as? String else {
            errorInfo = "Unable to determine application-identifier"
            errorShow = true
            return
        }
        
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return
        }
        
        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }
        
        if(bundleId != correctBundleId) {
            errorInfo = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
            errorShow = true
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
    }
    
    func checkGetTaskAllow() {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil), (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            errorInfo = "lc.settings.notDevCert".loc
            errorShow = true
            return
        }
    }
    
    func checkPrivateContainerBookmark() {
        if sharedModel.multiLCStatus == 2 {
            return
        }
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil {
            return
        }
        
        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else {
            errorInfo = "Failed to create bookmark for Documents folder?"
            errorShow = true
            return
        }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
    }
}
