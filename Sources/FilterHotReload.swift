import Foundation
import NetworkExtension

extension FilterController {
    func prepareHotReloadProposal(completion: @escaping (Result<HotReloadProposal, LocalizedMessage>) -> Void) {
        GuardControlQueue.queue.async {
            let finish: (Result<HotReloadProposal, LocalizedMessage>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            guard self.configured == true, self.active, !self.pending, !self.hotReload.isBusy,
                  self.hotReloadAvailable,
                  let endpoint = self.requirements.proxy,
                  let generation = self.providerGeneration,
                  let bootID = self.providerBootID,
                  let sessionID = self.controlSessionID else {
                finish(.failure(LocalizedMessage(
                    "过滤器状态未同步或操作进行中，暂时不能热更新绑定。",
                    "Filter status is unavailable or an operation is in progress; hot reload cannot start."
                )))
                return
            }
            let baseRequirements = self.requirements
            let currentDigest = self.providerProfileDigest ?? baseRequirements.expectedProfileDigest
            self.hotReloadQueue.async {
                let candidate = LocalSurgeAuditor.inspectHotReloadCandidate(requirements: baseRequirements)
                GuardControlQueue.queue.async {
                    switch candidate {
                    case .failure(let error):
                        finish(.failure(error))
                    case .success(let info):
                        guard self.configured == true, self.active, !self.pending, !self.hotReload.isBusy,
                              self.providerGeneration == generation,
                              self.providerBootID == bootID,
                              self.controlSessionID == sessionID else {
                            finish(.failure(GuardString.changedNotSaved.message))
                            return
                        }
                        let proposal = HotReloadProposal(
                            previousDigest: currentDigest,
                            candidateDigest: info.digest,
                            endpoint: endpoint,
                            surgePolicy: baseRequirements.surgePolicy,
                            expectedExitAddresses: baseRequirements.expectedExitAddresses,
                            sectionLineCounts: info.sectionCounts,
                            providerGeneration: generation,
                            bootID: bootID,
                            controlSessionID: sessionID,
                            capturedAt: Date()
                        )
                        self.hotReload.reset()
                        guard self.hotReload.beginReview(proposal) else {
                            finish(.failure(GuardString.changedNotSaved.message))
                            return
                        }
                        self.send(report: nil, blockReason: "host-blocked")
                        finish(.success(proposal))
                    }
                }
            }
        }
    }

    func cancelHotReloadReview() {
        GuardControlQueue.queue.async {
            self.hotReload.cancelReview()
            self.onUpdate?()
        }
    }

    func commitHotReload(_ proposal: HotReloadProposal, completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        GuardControlQueue.queue.async {
            let finish: (Result<Void, LocalizedMessage>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            guard !self.pending, !self.hotReload.isBusy else {
                finish(.failure(GuardString.changedNotSaved.message)); return
            }
            let previousRequirements = self.requirements
            let candidateRequirements = proposal.updatedRequirements(from: previousRequirements)
            self.pending = true
            self.onUpdate?()
            // Re-verify live Surge immediately before committing so concurrent edits during review are never silently approved.
            self.hotReloadQueue.async {
                let recheck = LocalSurgeAuditor.inspectHotReloadCandidate(requirements: candidateRequirements)
                GuardControlQueue.queue.async {
                    guard case .success(let fresh) = recheck, fresh.digest == proposal.candidateDigest else {
                        self.pending = false
                        self.hotReload.reset()
                        self.onUpdate?()
                        finish(.failure(LocalizedMessage(
                            "审阅期间 Surge 配置再次发生变化或不满足契约，已取消热更新并保持阻断。请重新审阅。",
                            "Surge changed during review or no longer satisfies the contract. Hot reload cancelled; connections stay blocked."
                        )))
                        return
                    }
                    guard self.hotReload.beginCommit(
                        previous: previousRequirements,
                        proposal: proposal,
                        freshDigest: fresh.digest,
                        active: self.active,
                        currentBootID: self.providerBootID,
                        currentSessionID: self.controlSessionID,
                        currentGeneration: self.providerGeneration
                    ) else {
                        self.pending = false
                        self.hotReload.reset()
                        self.onUpdate?()
                        finish(.failure(LocalizedMessage(
                            "过滤器控制通道已变化或失联，已取消热更新并保持阻断。",
                            "Filter control session changed or disconnected. Hot reload cancelled; connections stay blocked."
                        )))
                        return
                    }
                    self.persistHotReloadPreferences(proposal: proposal, previous: previousRequirements, completion: finish)
                }
            }
        }
    }

    private func persistHotReloadPreferences(proposal: HotReloadProposal,
                                             previous: RouteRequirements,
                                             completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            GuardControlQueue.queue.async {
                guard let self else { return }
                guard error == nil, manager.isEnabled,
                      let existing = manager.providerConfiguration,
                      existing.filterDataProviderBundleIdentifier == FilterConstants.bundleID,
                      let previousVendor = existing.vendorConfiguration,
                      FilterScope.ownerUID(previousVendor["ownerUID"] as? NSNumber) == geteuid(),
                      previousVendor["fixedRelayPolicy"] == nil else {
                    _ = self.hotReload.preferencesFailed()
                    self.pending = false
                    self.onUpdate?()
                    completion(.failure(LocalizedMessage(
                        "无法核验当前用户的系统过滤器配置，未执行热更新并保持阻断。",
                        "Could not verify the current user's enabled system filter configuration; hot reload aborted."
                    )))
                    return
                }
                var updatedVendor = previousVendor
                updatedVendor["expectedProfileDigest"] = proposal.candidateDigest
                updatedVendor["expectedExits"] = proposal.expectedExitAddresses
                let updatedConfiguration = NEFilterProviderConfiguration()
                updatedConfiguration.filterSockets = existing.filterSockets
                updatedConfiguration.filterPackets = existing.filterPackets
                updatedConfiguration.filterDataProviderBundleIdentifier = existing.filterDataProviderBundleIdentifier
                updatedConfiguration.vendorConfiguration = updatedVendor
                manager.providerConfiguration = updatedConfiguration
                manager.isEnabled = true
                manager.saveToPreferences { saveError in
                    GuardControlQueue.queue.async {
                        if saveError != nil {
                            _ = self.hotReload.preferencesFailed()
                            self.pending = false
                            self.onUpdate?()
                            completion(.failure(LocalizedMessage(
                                "写入系统过滤器配置失败，未更新绑定并保持阻断。",
                                "Could not save updated system filter preferences; binding unchanged and connections stay blocked."
                            )))
                            return
                        }
                        guard let syncedProposal = self.hotReload.preferencesSaved() else {
                            self.rollbackPreferences(previousVendor) { _ in
                                self.pending = false; self.hotReload.reset(); self.onUpdate?()
                                completion(.failure(GuardString.changedNotSaved.message))
                            }
                            return
                        }
                        self.sendReloadBindingToProvider(proposal: syncedProposal, previousVendor: previousVendor, completion: completion)
                    }
                }
            }
        }
    }

    private func sendReloadBindingToProvider(proposal: HotReloadProposal,
                                             previousVendor: [String: Any],
                                             completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        guard let connection = self.connection,
              let proxyEndpoint = self.requirements.proxy else {
            self.handleProviderReloadFailure(previousVendor: previousVendor, reason: "control-lost",
                errorMessage: LocalizedMessage("过滤器控制通道中断，已回滚配置并保持阻断。", "Filter control channel disconnected; rolled back preferences and kept blocking."),
                completion: completion)
            return
        }
        let approved = (previousVendor["protectedBundleIDs"] as? [String]) ?? self.selectedBundleIDs
        let newScope = PolicyEvidenceVerifier.scope(proxy: proxyEndpoint, bundles: approved, exits: proposal.expectedExitAddresses)
        self.policyRequestID += 1
        let requestID = self.policyRequestID
        let generation = self.callbacks.generation
        let update = FilterBindingUpdate(
            protocolVersion: 2,
            sequence: UInt64(requestID),
            providerGeneration: proposal.providerGeneration,
            bootID: proposal.bootID,
            controlSessionID: proposal.controlSessionID,
            previousProfileDigest: proposal.previousDigest,
            expectedProfileDigest: proposal.candidateDigest,
            expectedExits: proposal.expectedExitAddresses,
            scopeDigest: newScope
        )
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(update) else {
            self.handleProviderReloadFailure(previousVendor: previousVendor, reason: "encode-failed",
                errorMessage: GuardString.changedNotSaved.message, completion: completion)
            return
        }
        var settled = false
        let settle: (Bool, LocalizedMessage?) -> Void = { accepted, failure in
            guard !settled else { return }
            settled = true
            self.hotReloadDisconnectHandler = nil
            if accepted, let nextRequirements = self.hotReload.providerAccepted(),
               let encoded = try? JSONEncoder().encode(nextRequirements) {
                self.requirements = nextRequirements
                UserDefaults.standard.set(encoded, forKey: "SurgeGuardRequirementsV1")
                self.providerProfileDigest = nextRequirements.expectedProfileDigest
                self.lastPolicyPayload = nil
                self.desktopUpdateUntil = nil
                self.auditor.invalidate()
                self.onPolicyInvalidated?()
                self.pending = false
                self.message = nil
                self.readStatus()
                self.onUpdate?()
                completion(.success(()))
            } else {
                self.handleProviderReloadFailure(
                    previousVendor: previousVendor,
                    reason: "provider-rejected",
                    errorMessage: failure ?? LocalizedMessage(
                        "过滤扩展拒绝了本次绑定同步，已回滚配置并保持阻断。",
                        "The filter extension rejected the binding reload; rolled back preferences and kept blocking."
                    ),
                    completion: completion
                )
            }
        }
        self.hotReloadDisconnectHandler = {
            settle(false, LocalizedMessage(
                "同步期间过滤器连接断开，已回滚配置并保持阻断。",
                "Filter connection dropped during binding sync; rolled back preferences and kept blocking."
            ))
        }
        GuardControlQueue.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.callbacks.generation == generation else { return }
            settle(false, LocalizedMessage(
                "等待过滤扩展同步超时，已回滚配置并保持阻断。",
                "Timed out waiting for filter binding sync; rolled back preferences and kept blocking."
            ))
        }
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.generation == generation else { return }
                settle(false, LocalizedMessage(
                    "同步期间过滤器连接断开，已回滚配置并保持阻断。",
                    "Filter connection dropped during binding sync; rolled back preferences and kept blocking."
                ))
            }
        } as? FilterControlProtocol
        remote?.reloadBinding(data) { [weak self] accepted in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.generation == generation else { return }
                settle(accepted, nil)
            }
        }
    }

    private func handleProviderReloadFailure(previousVendor: [String: Any],
                                             reason: String,
                                             errorMessage: LocalizedMessage,
                                             completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        _ = hotReload.providerFailed(reason: reason)
        lastPolicyPayload = nil
        desktopUpdateUntil = nil
        auditor.invalidate()
        onPolicyInvalidated?()
        rollbackPreferences(previousVendor) { rolledBack in
            self.hotReload.finishRollback()
            self.pending = false
            let finalMessage = rolledBack ? errorMessage : LocalizedMessage(
                "绑定同步失败且回滚系统过滤器配置失败；Guard 将因绑定不一致保持阻断，请重新检查或热更新。",
                "Binding sync failed and preference rollback also failed; Guard will stay blocked on binding mismatch. Recheck or retry hot reload."
            )
            self.message = finalMessage
            self.onUpdate?()
            completion(.failure(finalMessage))
        }
    }

    private func rollbackPreferences(_ previousVendor: [String: Any], completion: @escaping (Bool) -> Void) {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { error in
            GuardControlQueue.queue.async {
                guard error == nil, let existing = manager.providerConfiguration,
                      existing.filterDataProviderBundleIdentifier == FilterConstants.bundleID else {
                    completion(false); return
                }
                let restored = NEFilterProviderConfiguration()
                restored.filterSockets = existing.filterSockets
                restored.filterPackets = existing.filterPackets
                restored.filterDataProviderBundleIdentifier = existing.filterDataProviderBundleIdentifier
                restored.vendorConfiguration = previousVendor
                manager.providerConfiguration = restored
                manager.isEnabled = true
                manager.saveToPreferences { saveError in
                    GuardControlQueue.queue.async { completion(saveError == nil) }
                }
            }
        }
    }

    func abortInFlightHotReloadOnDisconnect() {
        if let handler = hotReloadDisconnectHandler {
            hotReloadDisconnectHandler = nil
            handler()
            return
        }
        if case .syncingProvider = hotReload.state {
            _ = hotReload.providerFailed(reason: "control-lost")
            hotReload.finishRollback()
            pending = false
        } else if case .reviewing = hotReload.state {
            hotReload.cancelReview()
        }
    }

    func startDesktopUpdateWindow(duration: TimeInterval = DesktopSelfUpdatePolicy.defaultDuration) -> Bool {
        guard active, !blocking, routeGate == .matched, !hasBindingMismatch, !pending, !hotReload.isBusy else { return false }
        let bounded = min(max(60, duration), DesktopSelfUpdatePolicy.maxDuration)
        desktopUpdateUntil = LeaseClock.now + bounded
        desktopVersionUpdated = false
        desktopUpdateTracker.begin(currentVersion: DesktopUpdateTracker.installedDesktopVersion())
        lastPolicyPayload = nil
        onUpdate?()
        return true
    }

    func stopDesktopUpdateWindow() {
        desktopUpdateUntil = nil
        providerDesktopUpdateActive = false
        providerDesktopUpdateRemaining = 0
        lastPolicyPayload = nil
        onUpdate?()
    }

    func clearDesktopVersionUpdatedFlag() {
        desktopVersionUpdated = false
        desktopUpdateTracker.clear()
        onUpdate?()
    }
}
