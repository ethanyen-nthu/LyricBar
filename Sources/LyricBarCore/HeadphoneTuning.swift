// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Equalizer settings that even out what a pair of headphones adds or leaves out by itself.
///
/// The numbers come from AutoEq by Jaakko Pasanen (MIT License, https://github.com/jaakkopasanen/AutoEq), which works
/// them out from measurements by oratory1990, crinacle, Rtings and others for ten bands exactly like these. Where a
/// model was measured by several people the middle value is taken, rounded to half a decibel. The lowest and the
/// highest band are kept small: measurements disagree most there.
public struct HeadphoneTuning: Equatable, Sendable {
    public let name: String
    public let gains: [Double]

    public static let all: [HeadphoneTuning] = [
        HeadphoneTuning(name: "AirPods (2nd generation)", gains: [4, 5, 1, 1, 2, 2, -5, 1, -2, -2]),
        HeadphoneTuning(name: "AirPods (3rd generation)", gains: [4, 1, -1, -0.5, 1, 0.5, -3.5, 1.5, 1, 2]),
        HeadphoneTuning(name: "AirPods 4", gains: [2, -2, -2, -2.5, -0.5, -2.5, -1, 6, 0.5, -2]),
        HeadphoneTuning(name: "AirPods 4 (noise cancelling)", gains: [4, -2, -1, -1.5, 0, -1.5, -2, 6, -1, -2]),
        HeadphoneTuning(name: "AirPods Pro (1st generation)", gains: [3, 1, 1, -1, -2, 0.5, -1, 2.5, 0.5, -2]),
        HeadphoneTuning(name: "AirPods Pro 2", gains: [-1.5, 1, -0.5, -1.5, -1.5, 0.5, 1.5, 1.5, 1, 2]),
        HeadphoneTuning(name: "AirPods Max", gains: [-4, -1, -1.5, -2, -0.5, -3, 1.5, 4, 3, -2]),
        HeadphoneTuning(name: "EarPods", gains: [4, 5, 1, 1, 1, 1, -4.5, 1.5, -3.5, -2]),
        HeadphoneTuning(name: "Beats Fit Pro", gains: [-1.5, -0.5, 1, 1.5, 1.5, -0.5, -1.5, -1, -1, 2]),
        HeadphoneTuning(name: "Beats Powerbeats Pro", gains: [-1, 0, -1.5, 0.5, 1, -1, -3, 1, 3.5, -2]),
        HeadphoneTuning(name: "Beats Solo 4", gains: [1.5, 0.5, 1.5, 1.5, 2, -2, 1.5, -4, -1.5, 2]),
        HeadphoneTuning(name: "Beats Studio Buds", gains: [-2, 1.5, 1.5, 3.5, -0.5, -1.5, -4, 1.5, 1, -2]),
        HeadphoneTuning(name: "Beats Studio Pro", gains: [-4, 3, -1.5, 4, 1.5, -0.5, -3, 1, -4, 0]),
        HeadphoneTuning(name: "Bose QuietComfort 45", gains: [-0.5, -0.5, -2.5, -1, 1.5, 2, 0, -3, 2, -2]),
        HeadphoneTuning(name: "Bose QuietComfort Earbuds II", gains: [-4, -1, -0.5, 0.5, 1.5, 3, -1, -4, -0.5, 2]),
        HeadphoneTuning(name: "Bose QuietComfort Ultra", gains: [-4, -1.5, -0.5, 1, 0.5, 0.5, -1.5, -1, 1, 2]),
        HeadphoneTuning(name: "Samsung Galaxy Buds2 Pro", gains: [-3, 0, -1, -1, 0, 0, 0.5, -2, 2.5, -2]),
        HeadphoneTuning(name: "Sennheiser HD 600", gains: [4, 4.5, -0.5, -1.5, 1, -0.5, 0, -1, 3, -2]),
        HeadphoneTuning(name: "Sennheiser HD 650", gains: [4, 2.5, -1, -2, 0.5, -0.5, 0.5, -1, 4, -2]),
        HeadphoneTuning(name: "Sennheiser Momentum 4", gains: [-4, -3, -3, -2, 1, -2, 6, -0.5, 1, 0]),
        HeadphoneTuning(name: "Sony WF-1000XM4", gains: [0, -0.5, -2.5, -2.5, -2, 0.5, 0, 2.5, 4, -2]),
        HeadphoneTuning(name: "Sony WF-1000XM5", gains: [-1, -0.5, -2.5, -2, 0, 1, 0, 2, 0, 2]),
        HeadphoneTuning(name: "Sony WH-1000XM4", gains: [-3.5, -1.5, -6, -1.5, 1, -0.5, 5, -1, 1, 1.5]),
        HeadphoneTuning(name: "Sony WH-1000XM5", gains: [-3.5, -1, -5, -3, 1.5, 4, 1, 0, 1.5, 2]),
        HeadphoneTuning(name: "Sony WH-1000XM6", gains: [-4, -4, -4, -2, 0.5, 3, -2.5, 1, 4, -1]),
        HeadphoneTuning(name: "Sony MDR-7506", gains: [3, -1, 0, 2, 0.5, 1, -0.5, -2, -2.5, 2]),
        HeadphoneTuning(name: "Audio-Technica ATH-M50x", gains: [-0.5, 1.5, -5, 1.5, 1.5, -1, -0.5, -0.5, 3, -2]),
        HeadphoneTuning(name: "Beyerdynamic DT 770 Pro", gains: [0, -0.5, -2, 2.5, -0.5, -0.5, 0, 3, -4, -2]),
        HeadphoneTuning(name: "Beyerdynamic DT 990 Pro", gains: [4, 1, -2, -1.5, 3, 1, 1, 1, -4, -2]),
    ]

    /// The tuning an equalizer curve is, if it is one.
    public static func matching(_ gains: [Double]) -> HeadphoneTuning? {
        all.first { $0.gains.count == gains.count && zip($0.gains, gains).allSatisfy { abs($0 - $1) < 0.05 } }
    }

    /// The likeliest model for the name a device goes by ("Ethan\u{2019}s AirPods Pro"). The Mac does not say which
    /// generation of AirPods it is, so the newer one that was measured is offered.
    public static func suggestion(for device: String) -> HeadphoneTuning? {
        let said = device.lowercased()
        func named(_ name: String) -> HeadphoneTuning? { all.first { $0.name == name } }
        if said.contains("airpods max") { return named("AirPods Max") }
        if said.contains("airpods pro") { return named("AirPods Pro 2") }
        if said.contains("airpods") { return named("AirPods 4") }
        // The model number or the words after the maker's name.
        return all.first { tuning in
            guard !tuning.name.hasPrefix("AirPods"), let maker = tuning.name.firstIndex(of: " ") else { return false }
            return said.contains(tuning.name[tuning.name.index(after: maker)...].lowercased())
        }
    }
}
