import Foundation

extension PanelSession {
    func setInbound(_ ib: Inbound, enabled: Bool) async {
        guard !isBusy(.inbound(ib.id)) else { return }
        patchInbound(ib.id) { $0.enable = enabled }
        let ok = await perform(
            enabled ? L("service.inbound.enabled \(ib.title)") : L("service.inbound.disabled \(ib.title)"), key: .inbound(ib.id)
        ) {
            do {
                try await api.call(.post, "panel/api/inbounds/setEnable/\(ib.id)", json: ["enable": enabled])
            } catch PanelAPI.Failure.notFound {
                try await api.call(.post, "panel/api/inbounds/update/\(ib.id)", json: ib.updatePayload(enable: enabled))
            }
        }
        if !ok { patchInbound(ib.id) { $0.enable = ib.enable } }
    }

    func resetTraffic(_ ib: Inbound) async {
        await perform(L("service.inbound.trafficReset \(ib.title)")) {
            try await api.call(.post, "panel/api/inbounds/\(ib.id)/resetTraffic")
        }
    }

    func delete(_ ib: Inbound) async {
        await perform(L("service.inbound.deleted \(ib.title)")) {
            try await api.call(.post, "panel/api/inbounds/del/\(ib.id)")
        }
    }

    func duplicateInbound(_ d: InboundDraft) async -> Bool {
        if let err = InboundBuilder.validate(d) { show(err, error: true); return false }
        return await perform(L("service.inbound.created \(d.remark) \(d.port)")) {
            var settings = d.settingsJSON ?? [:]
            settings["clients"] = []
            let payload: [String: Any] = [
                "up": 0, "down": 0, "total": 0, "remark": d.remark, "enable": true, "expiryTime": 0,
                "listen": d.listen, "port": d.port, "protocol": d.proto,
                "settings": jsonString(settings), "streamSettings": jsonString(d.streamJSON ?? [:]),
                "sniffing": jsonString(d.sniffingJSON ?? [:]),
            ]
            try await api.call(.post, "panel/api/inbounds/add", json: payload)
        }
    }

    /// Клиенты в редакторе скрыты и при сохранении возвращаются как были.
    func editDraft(for ib: Inbound) -> InboundDraft {
        var d = InboundBuilder.draft(copying: ib)
        d.remark = ib.remark
        return d
    }

    /// update перезаписывает settings целиком: клиентов возвращаем как были
    func updateInbound(_ ib: Inbound, _ d: InboundDraft) async -> Bool {
        if let err = InboundBuilder.validate(d) { show(err, error: true); return false }
        return await perform(L("service.inbound.updated \(d.remark)")) {
            var settings = d.settingsJSON ?? [:]
            settings["clients"] = ib.settings["clients"].any
            var payload = ib.updatePayload()
            payload["remark"] = d.remark
            payload["port"] = d.port
            payload["listen"] = d.listen
            payload["settings"] = jsonString(settings)
            payload["streamSettings"] = jsonString(d.streamJSON ?? [:])
            payload["sniffing"] = jsonString(d.sniffingJSON ?? [:])
            try await api.call(.post, "panel/api/inbounds/update/\(ib.id)", json: payload)
        }
    }
}
