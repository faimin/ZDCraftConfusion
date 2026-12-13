import Foundation

struct AgentPermissionRequest: Identifiable {
    let id: UUID
    let sessionID: UUID?
    let title: String
    let detail: String
}

@MainActor
extension AppState {
    var pendingPermissionTitle: String? { permissionRequests.first?.title }
    var pendingPermissionDetail: String? { permissionRequests.first?.detail }

    func requestPermission(title: String, detail: String, sessionID: UUID? = nil, policy: String? = nil) async -> Bool {
        guard !Task.isCancelled else { return false }
        if let sessionID, !activePermissionSessions.contains(sessionID) { return false }
        switch policy ?? permissionPolicy {
        case "自动允许": return true
        case "自动拒绝": return false
        default:
            let id = UUID()
            let allowed = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard !Task.isCancelled else { continuation.resume(returning: false); return }
                    permissionContinuations[id] = continuation
                    permissionRequests.append(AgentPermissionRequest(id: id, sessionID: sessionID, title: title, detail: detail))
                    executionLog("等待权限审批：\(title)（当前 \(permissionRequests.count) 项）")
                }
            } onCancel: {
                Task { @MainActor in self.answerPermission(false, requestID: id) }
            }
            return allowed && !Task.isCancelled
        }
    }

    func answerPermission(_ allow: Bool, requestID: UUID? = nil) {
        guard let id = requestID ?? permissionRequests.first?.id,
              let index = permissionRequests.firstIndex(where: { $0.id == id }) else { return }
        let request = permissionRequests.remove(at: index)
        let validSession = request.sessionID.map { activePermissionSessions.contains($0) } ?? true
        permissionContinuations.removeValue(forKey: id)?.resume(returning: allow && validSession)
        executionLog("权限\(allow && validSession ? "已允许" : "已拒绝")：\(request.title)")
    }

    func endPermissionSession(_ id: UUID) {
        activePermissionSessions.remove(id)
        for request in permissionRequests where request.sessionID == id {
            answerPermission(false, requestID: request.id)
        }
    }

    func denyAllPermissions() {
        for request in permissionRequests { answerPermission(false, requestID: request.id) }
    }
}
