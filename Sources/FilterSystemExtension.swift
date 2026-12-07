import Foundation
import NetworkExtension
import SystemExtensions

extension FilterController: OSSystemExtensionRequestDelegate {
    func activate(protectedBundleIDs: [String]) {
        guard bundled else {
            message = LocalizedMessage("过滤扩展尚未安装：需要带 Network Extension 权限的签名版本。", "Filter not bundled: a build signed with Network Extension provisioning is required.")
            onUpdate?(); return
        }
        guard requirements.localAuditConfigured else {
            message = LocalizedMessage("先设置专用代理端口、固定上游与已审阅配置摘要；未发起系统配置。", "Set dedicated proxy port, pinned upstream and reviewed profile digest before setup.")
            onUpdate?(); return
        }
        guard !pending, Set(protectedBundleIDs).count <= 128,
              protectedBundleIDs.allSatisfy(FilterDecisionState.validBundleID) else {
            message = LocalizedMessage("操作进行中或范围无效；未扩大目标。", "Operation pending or invalid scope; targets unchanged.")
            onUpdate?(); return
        }
        selectedBundleIDs = Array(Set(protectedBundleIDs)).sorted()
        pending = true
        extensionApproval = LocalizedMessage("请求中", "Requested")
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: FilterConstants.bundleID, queue: GuardControlQueue.queue)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
        onUpdate?()
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        extensionApproval = LocalizedMessage("等待用户批准", "Awaiting user approval")
        message = LocalizedMessage("请在系统设置中批准网络过滤扩展。批准前未启用拦截。", "Approve the network extension in System Settings. Protection is not active before approval.")
        onUpdate?()
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        if request === removalRequest {
            removalRequest = nil; pending = false
            message = LocalizedMessage("系统扩展移除失败；配置已停用，稍后可重试移除。", "Extension removal failed; configuration disabled, removal can be retried.")
            onUpdate?(); return
        }
        removalRequest = nil; pending = false; acknowledgement.invalidate()
        extensionApproval = LocalizedMessage("失败／未确认", "Failed / unconfirmed")
        message = LocalizedMessage("网络过滤器未能启用：\(error.localizedDescription)", "Could not enable the filter: \(error.localizedDescription)")
        onUpdate?()
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        if request === removalRequest {
            removalRequest = nil; pending = false; extensionApproval = LocalizedMessage("已请求移除", "Removal requested")
            message = result == .completed ? LocalizedMessage("扩展移除完成；不再保护连接。", "Extension removal completed; connections are no longer protected.") : LocalizedMessage("停用完成，移除需重启后确认。", "Disabled; confirm removal after restart.")
            onUpdate?(); return
        }
        guard result == .completed else {
            pending = false
            extensionApproval = LocalizedMessage("需要重启", "Restart required")
            message = LocalizedMessage("系统要求重启后才能启用过滤器。", "The system requires a restart before the filter can be enabled.")
            onUpdate?(); return
        }
        extensionApproval = LocalizedMessage("激活请求完成", "Activation request completed")
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            GuardControlQueue.queue.async {
                guard let self else { return }
                if let error { self.request(request, didFailWithError: error); return }
                if let identifier = manager.providerConfiguration?.filterDataProviderBundleIdentifier,
                   identifier != FilterConstants.bundleID {
                    self.pending = false
                    self.message = LocalizedMessage("发现其他过滤器配置，已停止，未覆盖它。", "Another filter configuration was found; it was not overwritten.")
                    self.onUpdate?(); return
                }
                if manager.providerConfiguration != nil,
                   FilterScope.ownerUID(manager.providerConfiguration?.vendorConfiguration?["ownerUID"] as? NSNumber) != geteuid() {
                    self.pending = false
                    self.message = LocalizedMessage("现有过滤器不属于当前用户，未修改。", "The existing filter does not belong to this user; it was not changed.")
                    self.onUpdate?(); return
                }
                if manager.isEnabled && manager.providerConfiguration?.vendorConfiguration?["fixedRelayPolicy"] != nil {
                    self.pending = false; self.message = LocalizedMessage("旧版保护仍启用，未覆盖。", "Legacy protection is still enabled; not overwritten."); self.onUpdate?(); return
                }
                let configuration = NEFilterProviderConfiguration()
                configuration.filterSockets = true
                configuration.filterPackets = false
                configuration.filterDataProviderBundleIdentifier = FilterConstants.bundleID
                guard let desiredProxy = self.requirements.proxy else {
                    self.pending = false; self.onUpdate?(); return
                }
                configuration.vendorConfiguration = ["ownerUID": NSNumber(value: geteuid()), "protectedBundleIDs": self.selectedBundleIDs,
                                                     "proxyAddress": desiredProxy.address, "proxyPort": String(desiredProxy.port), "proxyKind": desiredProxy.kind,
                                                     "expectedProfileDigest": self.requirements.expectedProfileDigest, "expectedExits": self.requirements.expectedExitAddresses]
                manager.providerConfiguration = configuration
                manager.localizedDescription = "fuck-anthropic guard"
                manager.isEnabled = true
                manager.saveToPreferences { error in
                    GuardControlQueue.queue.async {
                        self.pending = false
                        if let error { self.request(request, didFailWithError: error); return }
                        self.configured = true
                        self.connect()
                    }
                }
            }
        }
    }

    func disable(completion: ((Bool) -> Void)? = nil) {
        guard !pending else { completion?(false); return }
        pending = true
        message = LocalizedMessage("正在停用过滤器配置…", "Disabling filter configuration…")
        onUpdate?()
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            if error == nil && manager.providerConfiguration == nil {
                GuardControlQueue.queue.async {
                    guard let self else { completion?(false); return }
                    self.pending = false; self.finishDisable(); self.onUpdate?(); completion?(true)
                }; return
            }
            guard error == nil, manager.providerConfiguration?.filterDataProviderBundleIdentifier == FilterConstants.bundleID,
                  FilterScope.ownerUID(manager.providerConfiguration?.vendorConfiguration?["ownerUID"] as? NSNumber) == geteuid() else {
                GuardControlQueue.queue.async {
                    self?.pending = false
                    self?.message = LocalizedMessage("无法确认这是当前用户的过滤器，未修改配置。", "Could not verify ownership of this filter; no settings were changed.")
                    self?.onUpdate?()
                    completion?(false)
                }
                return
            }
            manager.isEnabled = false
            manager.saveToPreferences { error in
                GuardControlQueue.queue.async {
                    guard let self else { completion?(false); return }
                    self.pending = false
                    if error == nil { self.finishDisable() }
                    else { self.message = LocalizedMessage("关闭过滤器失败，请在系统设置中检查。", "Could not disable the filter; check System Settings.") }
                    self.onUpdate?()
                    completion?(error == nil)
                }
            }
        }
    }

    private func requestRemoval() {
        let request = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: FilterConstants.bundleID, queue: GuardControlQueue.queue)
        removalRequest = request; request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request); onUpdate?()
    }

    func uninstall() {
        disable { [weak self] success in
            guard let self, success else { return }
            self.pending = true
            let manager = NEFilterManager.shared()
            manager.loadFromPreferences { error in
                if error == nil && manager.providerConfiguration == nil {
                    GuardControlQueue.queue.async { self.requestRemoval() }; return
                }
                guard error == nil,
                      manager.providerConfiguration?.filterDataProviderBundleIdentifier == FilterConstants.bundleID,
                      FilterScope.ownerUID(manager.providerConfiguration?.vendorConfiguration?["ownerUID"] as? NSNumber) == geteuid() else {
                    GuardControlQueue.queue.async { self.pending = false; self.onUpdate?() }; return
                }
                manager.removeFromPreferences { error in
                    GuardControlQueue.queue.async {
                        if error != nil {
                            self.pending = false
                            self.message = LocalizedMessage("配置移除失败；过滤器已停用，可重试。", "Configuration removal failed; filter disabled, retry available.")
                            self.onUpdate?(); return
                        }
                        self.requestRemoval()
                    }
                }
            }
        }
    }
}
