import Foundation
import RabbitEarsAPI

extension PlayerModel {
    /// A station asks for playback again; anything else sends the group that
    /// changed. A failed send never stops playback; the next tick retries it.
    public func capabilitiesChanged(_ group: CapabilityGroup) async {
        guard stream != nil, cast == nil else { return }
        let facts = capabilities.facts()
        if let station {
            // Starting a stream raises screen and route notifications that change nothing it was asked with.
            if let askedWith, askedWith.facts == facts, askedWith.quality == quality { return }
            return await retune(station)
        }
        // The facts name no network, so a move from home to a network with the same ones is found only by
        // asking again, however fresh the last check.
        var moved = false
        if group == .network {
            let home = endpoint.atHome
            await endpoint.confirmHome(using: client, on: facts.path, force: home)
            moved = endpoint.atHome != home
        }
        if let sent = askedWith, !moved {
            let unchanged =
                switch group {
                case .display: facts.screen == sent.facts.screen
                case .audioRoute: facts.route == sent.facts.route
                case .network: facts.path == sent.facts.path && quality == sent.quality
                }
            if unchanged { return }
        }
        await send(group)
    }

    func send(_ group: CapabilityGroup) async {
        guard let session = stream?.sessionId else { return }
        let facts = capabilities.facts()
        if group == .network { await endpoint.confirmHome(using: client, on: facts.path) }
        let sent = await update(surfacing: false) { [self] client in
            switch group {
            case .display:
                try await client.updatePlaybackDisplay(path: .init(sessionId: session), body: .json(display(facts)))
                    .ok.body.json
            case .audioRoute:
                try await client.updatePlaybackAudioRoute(
                    path: .init(sessionId: session), body: .json(CapabilitySnapshotBuilder.audioRoute(facts.route))
                ).ok.body.json
            case .network:
                try await client.updatePlaybackNetwork(
                    path: .init(sessionId: session),
                    body: .json(
                        CapabilitySnapshotBuilder.network(
                            facts.path, server: endpoint, maxBitrate: quality.maxBitrate, auto: quality == .auto))
                ).ok.body.json
            }
        }
        guard sent else {
            unsent.insert(group)
            return
        }
        unsent.remove(group)
        switch group {
        case .display: askedWith?.facts.screen = facts.screen
        case .audioRoute: askedWith?.facts.route = facts.route
        case .network:
            askedWith?.facts.path = facts.path
            askedWith?.quality = quality
        }
    }
}
