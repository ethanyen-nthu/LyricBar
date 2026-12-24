// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The small network that says, for every moment of a stretch of music, how likely it is that somebody is singing.
///
/// It learnt that from 93 songs marked by people (the Jamendo Corpus for Singing Voice Detection, CC BY 4.0). The
/// numbers come from `scripts/singing-model/train.py`, where how well it does on other songs is written down too.
struct SingingModel: Sendable {
    static let shared = SingingModel()

    static let bands = 48

    private struct Layer: Sendable {
        var weights: [Float]
        var bias: [Float]
    }

    private static let shapes: [(weights: Int, bias: Int)] = [(12 * 9, 12), (20 * 12 * 9, 20), (24 * 20 * 9, 24), (32 * 144, 32)]
        + (0..<4).flatMap { _ in [(32 * 5, 32), (32 * 32, 32)] } + [(32, 1)]
    private let layers: [Layer]

    private init() {
        let data = Data(base64Encoded: Self.packed) ?? Data()
        let raw = [UInt8](data)
        var at = 0
        var tensor = 0
        func take(_ count: Int) -> [Float] {
            defer { at += count; tensor += 1 }
            return (at..<(at + count)).map { i in
                Float(Int16(bitPattern: UInt16(raw[i * 2]) | UInt16(raw[i * 2 + 1]) << 8)) * Self.scales[tensor]
            }
        }
        layers = Self.shapes.map { Layer(weights: take($0.weights), bias: take($0.bias)) }
    }

    /// `input` holds the 48 bands one after another, each with `frames` values fifty a second. The answer has one value
    /// for every two frames: above zero means singing is more likely than not.
    func logits(_ input: [Float], frames: Int) -> [Float] {
        guard frames > 1, input.count == Self.bands * frames else { return [] }
        var steps = (frames + 1) / 2
        var x = convolve(input, channels: 1, rows: 48, columns: frames, out: 12, layers[0], columnStride: 2)
        x = convolve(x, channels: 12, rows: 24, columns: steps, out: 20, layers[1], columnStride: 1)
        x = convolve(x, channels: 20, rows: 12, columns: steps, out: 24, layers[2], columnStride: 1)
        x = mix(x, inputs: 144, columns: steps, layers[3], out: 32, rectify: true)
        for i in 0..<4 {
            let spread = spreadOut(x, columns: steps, dilation: 1 << i, layers[4 + i * 2])
            let mixed = mix(spread, inputs: 32, columns: steps, layers[5 + i * 2], out: 32, rectify: true)
            for j in x.indices { x[j] += mixed[j] }
        }
        steps = x.count / 32
        return mix(x, inputs: 32, columns: steps, layers[12], out: 1, rectify: false)
    }

    /// A three by three convolution that halves the rows, followed by dropping what is below zero.
    private func convolve(_ x: [Float], channels: Int, rows: Int, columns: Int, out: Int, _ layer: Layer, columnStride: Int) -> [Float] {
        let outRows = (rows + 1) / 2
        let outColumns = columnStride == 1 ? columns : (columns + 1) / 2
        var y = [Float](repeating: 0, count: out * outRows * outColumns)
        x.withUnsafeBufferPointer { source in
            y.withUnsafeMutableBufferPointer { target in
                for o in 0..<out {
                    for r in 0..<outRows {
                        let base = (o * outRows + r) * outColumns
                        let bias = layer.bias[o]
                        for t in 0..<outColumns { target[base + t] = bias }
                        for c in 0..<channels {
                            for kr in 0..<3 {
                                let row = r * 2 + kr - 1
                                guard row >= 0, row < rows else { continue }
                                let from = (c * rows + row) * columns
                                for kc in 0..<3 {
                                    let w = layer.weights[((o * channels + c) * 3 + kr) * 3 + kc]
                                    let shift = kc - 1
                                    // The places where both ends are inside.
                                    let first = shift < 0 ? 1 : 0
                                    var last = outColumns - 1
                                    while last >= first, last * columnStride + shift >= columns { last -= 1 }
                                    guard first <= last else { continue }
                                    if columnStride == 1 {
                                        for t in first...last { target[base + t] += w * source[from + t + shift] }
                                    } else {
                                        for t in first...last { target[base + t] += w * source[from + t * 2 + shift] }
                                    }
                                }
                            }
                        }
                        for t in 0..<outColumns where target[base + t] < 0 { target[base + t] = 0 }
                    }
                }
            }
        }
        return y
    }

    /// Every output a sum of all the inputs at the same moment.
    private func mix(_ x: [Float], inputs: Int, columns: Int, _ layer: Layer, out: Int, rectify: Bool) -> [Float] {
        var y = [Float](repeating: 0, count: out * columns)
        x.withUnsafeBufferPointer { source in
            y.withUnsafeMutableBufferPointer { target in
                for o in 0..<out {
                    let base = o * columns
                    let bias = layer.bias[o]
                    for t in 0..<columns { target[base + t] = bias }
                    for i in 0..<inputs {
                        let w = layer.weights[o * inputs + i]
                        let from = i * columns
                        for t in 0..<columns { target[base + t] += w * source[from + t] }
                    }
                    if rectify { for t in 0..<columns where target[base + t] < 0 { target[base + t] = 0 } }
                }
            }
        }
        return y
    }

    /// Each channel by itself, looking at five moments `dilation` apart.
    private func spreadOut(_ x: [Float], columns: Int, dilation: Int, _ layer: Layer) -> [Float] {
        var y = [Float](repeating: 0, count: x.count)
        x.withUnsafeBufferPointer { source in
            y.withUnsafeMutableBufferPointer { target in
                for c in layer.bias.indices {
                    let base = c * columns
                    for t in 0..<columns { target[base + t] = layer.bias[c] }
                    for k in 0..<5 {
                        let w = layer.weights[c * 5 + k]
                        let shift = (k - 2) * dilation
                        let first = max(0, -shift), last = min(columns, columns - shift)
                        guard first < last else { continue }
                        for t in first..<last { target[base + t] += w * source[base + t + shift] }
                    }
                }
            }
        }
        return y
    }

    private static let scales: [Float] = [
        1.47496885e-05, 9.82162328e-06, 2.72289089e-05, 6.78066635e-06, 1.82866206e-05, 9.16763020e-06,
        2.26031352e-05, 8.01239366e-06, 2.37588974e-05, 1.25176048e-05, 3.08048147e-05, 1.12265770e-05,
        3.15837678e-05, 1.03621169e-05, 3.61387938e-05, 1.21236762e-05, 2.49419954e-05, 1.75317582e-05,
        3.00214560e-05, 8.95204084e-06, 2.08267302e-05, 1.57802879e-05, 3.83378792e-05, 1.68937786e-05,
        7.45771922e-06, 3.31317688e-06
    ]

    private static let packed = """
        lPRo9UcYDb955Lq4bUaSFd//akFO/ZswNbg4uZ+S4RuZ//9/UUKMYsYpmsY8WVzfKpbjq17zjTKs3pbtbe3YKbjB5taLyT/X+dsylLsEOwrC9E\
        s/Ag9puclaQfPG60TpPqS5XwJRuYFv+FJ8Xz+jB9m0OW6sHa2FIl4pCKeXNNLJrKKve/Yb1HAebzvAWk5iKsqbGz5F8QpqJktX0AJTP3HI18Os\
        w7h0RRprnotZi9R34MkjKcdF76m5UniTOfs4qLdFEYXicKyZJf5vPLVL3wJLAtGc8wwOAvqtrU3sWv4BgDyrEq5VzBf7iwQYykIkPfzX8g/3aP\
        qh9Vn99QYo/+z6+MF05QXjmvQqDrTnICkZJJoZY+zk8trt3t6N7u7sHer1AD4V2/jhCokOg/xODmMBjgXB8NHU1RSZBdf8yBkPEjcKBiNSIrIQ\
        eewrOSYiIgwOWb9OGh24FcwbSx3c/tQQZQ/iDdImCvEACZ4lpM/Y4NT16dEm9DP33xFhGPIB0eGE+2z9ENyRA18QwNoYEkT+1QPHDPf/ARfzBU\
        /+Qgo+ConZidAEx3XZ7dSU3G/q8yMDKtAlwfRB/BjpdPQmDYTy4/1lBujy+wry+g4DhQ59Es4VPv9HDo34mCrNHYshqTOcLB8W4QeBDqwQN+et\
        9hnwfQBJC5n7ehpdCQYLNOzlDykQKwQ2BPYHr/VoDjMXd+0B6ZH4p/Qm9nMB5wBI/a/zdoq9iSv2AYDRiIYCf7C9wygNPLP3qAixhZi3gKyd9s\
        Uysp2vTxxUBeTxiP6H7QDgRPpX+Sb8GBJu/ub0WBW0/HvvBhZT+7kGiefj+1kUA/MV+V8D6vGT/uwX6gNEDJ34EAsVBeHsYi/vGvkPPO9R9GcA\
        qOmE8ZYABvH4/QAVfgQ9IYwYMvzQ+NP+dfkb0WbV0rwVy+LOobKDtp3NR9hq1pjZfvHTy5vdViCYzuq4nQXSGXn47RK3Fu/+8QvR6urrMBUf7K\
        /yEP7tCv702eti1mLl+d0pudndOfZPAr8eqflF4m3wiedM82n4kkiXFRzv1BVxI4UPGf7U+F//XAWvFvgQMv9dH2EtoQf//gIWweZz5ij+bBFu\
        CLYYuQIXFfchb/NiD5gWEAEIAVD5qhgu+ZbrgufbzYLBlP7C5yrrhe0r8xH9Nulv/KAULAx45ujsyyVqFVP9mAl39fYBogVO67n8OgQi/9jmsf\
        DlCzr8ifrgCcANS+mY9VwOhQfqFSUPV/qyJPsZZPNICT8PJvw49UQE3wSu6wjtkBPW/wH24OGJ2qfbidyE1h7o2vXM9gjwtDwdJrT/sNsZFngb\
        P6zU3MoGJwaKKgYze81Z6YkpabomwzHpBOruCxMaLsJ+9j0dnt2w7+4J5wNwEREYDvqaCVIO3dKY8dUQ2RzP4EDtBydY98/r3xo9A1kK0O6LGZ\
        sKp9YsAn8vPfg0+2sQbymr8jffmCfjILrhsQfJEOQABP8PC3XrJgWC/4EE9gne83v9uPm7+8f+l+c38l0K0A2ZDVEDOu0r66DtmAdB+53eXxyp\
        Eln2BOvd95sQ5NWZ9jgBT/iTBFsJ2/Rm/CMS0Mzm6E73wN2D3oz8SO3s/A7fPiw6EuX7hREaGGH7whW1Ajz9tzhRPI0qmAlkLTMhcAWNDucLSy\
        NmC4cSYgzgJDgQ6AeeAFHlNyVoEl0GQxdDGvf/p/lLCtUAm+te+KUj/w8kB9oTGu4A657xnxUHBcLrSg4RFKj+aPpvBlrz3vSU9Rnl7BwF6iTu\
        LuvQ8qr29vBXBpD4YQbQAs4L9+XN7yXfB9Mz583WtgZ3H1Qd0geFF5rwaBFyCg8DOA2NEXD78/QeAlYDTgmAFJoLnAj6GXsbrOUQ7w/9rebU+O\
        zovRPH/pIElr+823Tt56cG61kkOu8gHIglAPp73Sb2Quvmt7LNu+2Lqan2mPIi6jT347RpvoHPevlOBDYAwhUg/7AIy/0A778HH99b4nIOI/ry\
        8/T5qfj9CQIGswGmD4YVww5gAR0PBf7lB+bcxxDQHO8BEf/o+Zflr/r7CXT9+eg+FHwOJRWOFSAO+Puy+ADvWgfGAh39lDJlLZ8iXBy5G8T/BA\
        PZ/mHzqt903B7fGgukDekE/+rX5m7vewPOBDX7DwBE+Nb2b/8P/TUEmRd2BjoPJQszCGUGXg/d/dEEfy5TNaMvciG1Hcogg/W0Hvgg4dT5/l4V\
        BgJGDC4HA7cS86sHhzpkGWMYFdQEvsXGNgqHAsXy0QExBQP/ZPQK54TuX+dS49LarPg7CAsAPQFHAkwAyPWfAsP0HiSDNl8b4RpPG9MGMAGnCf\
        b7UPmh7zH6Lv/86gP8E/p37dblDOvU+OLsgwLKDfIGYwCqEd8KyOit0iTrsxyuHLk1HBXaDSgNPgFHH8sHdfjYBfsTUA32DNATY/uW9vT8TgIe\
        CgwOBReSFM0DSPtY/vsE2wEy+sgCMw61F6IIAAkeBI8hSwWlG31JjxKlFxMWygI7GvMghv7SEUv4dgQhF24AccL1xPP8eujx7JwGKvDj/DgOMQ\
        IgD8YDWdoY7GgBl/WP+Tb7lPwBCXb4ZwOX+G8MGwscAvP75Mww0wb/q/Lt6dPZev52B3IFkA7sDaL2kf8cCMP/BfBo93YIew09ASoMCetCA2gd\
        8M954hX/nN6u6lX+WrVlzUP3+/HF33vj1uEOCYEagO9z3PX7Jjkw6ragX+8XDcEYH/VI/ZcPfOgF8njpAPA78RDr6MYP1M/m1dft7eThluFeA0\
        LlRALM5ULf0wc76qHgizMKEr/uOGc0WdQnwC2pVW5DRjDm+KTeTBfnB6r1CetzB74dIwlb5uvkdCAc/LzL+BxpCY3xIPFrCfgLENhn+fgFB/dc\
        +Lnos/Cx9Vj0i+t2zunABeQ76RPdsfEOAIQdjr6Hy8b46v9xy4fMV/hG6nECcAUYCKH1z/V99q8MgALkCPkI2jqLId0OjQplB9jzphAbDScHZg\
        RVBpIEYQ0/BRQOM/Ly9ZkLj/2fBBUSr+I7CLkULdJB1Kzi8BFM/IkE2gcaBDcfQyiP8F33ejRBAU35Aig38DnegAe1/3oMVwe/+dD87RHcEjj/\
        E/gB+uj0fDj1LQMYkfZR6fvj/fxa6uDyOPYC+rvraAPI5gfvUe/29Qj3efjp4Sb8qOIK9B/2+Q+5Dg0QrCdTNBMvZg5mDSUFXA3O+Sn74fh85Q\
        rnPPgD4Wf2OwgvAxQP4/pm+g4Jv/ZPAnPsIg81CrsULfeHGeYaBwGW/y70gNw+/G3WHgIvHDv/bwBkHIL9bQQjAfAOovZv9PwDjwKA+xcPVgCL\
        58LshQbU8iT0aAu/4wPoAAGG6fPq+C/pN8MTpt6/2pX+P/r1/LUAYAv8MMQ7U9rU7+n3rAM6IowABPP9CMUMVOVe0u3s3e3gBHTr2B3XL1YSR+\
        Gy/iH+fgZI0dUAPCMO7aEEnhA772EHtO0F4I/wNBdOSfQklNv68EMGR+hk5c7c5xk48tfdxRN8EFXy4wXeB4oJuQ7tBuQHme9S9uH/ltuO4bXm\
        PsDQz7nV6PLN+jkLMOB76KXy7avPtuDaOP9V3bDYRBgME10JsPk09t4QRe/b8eMGJPem/SYBm/KEA+cNhtq+9lL8kg4oPCBD6wyhNfIhlxUQ+V\
        fkIslW5wMDf+0mHZMo4M/JLUJD0RbMEBn5siL/BoEBIBaSGtL9fs9a9PX41Pi9BPEKYhBQHR0N+Qa/F60OwQSKA50N3ueZ6o7w1+pGACT/gsQC\
        y/3eCPrw+FreM/1TJHsbCPU+BxL/ifTG8Tbpavvf+Q8CWgNS/hT6kP3i9uP4jflFEWIbNi7CLh0omhcSDNwUpvogCr/8FfYhEjL+R+j0CIcEMw\
        Ir9yb7rAb69/HyMA7p9z/2iRflCdrlchzzH7ANCimVHTIVEzNeJlEYhEUTSew+4SovQ94mgxeq/9z10wsz89HxwfaFF1cC4/qsEWcUWwUjGLAb\
        HfYvEBMO3vmm/u0JJvDcBXX2PO1KEMwAlAJs9Uf5mRkeAUjp9BFR/Ozml/0HDw8NvP4tC+sPxATRE40mcQo49WPvtRAe8aDxgQS3BvXnhf81+t\
        zkVg99BPnzrP718Cr0gxGQCNYLgR3AC9AEOvL7DpsXefxC8yr5Hgh2+mLyMP7FGgLnWfBS94/zA+m29q/sNvAMAOsDn/Pp++H7HeNq5NL50uRq\
        8fflZfRy8FzusCU/ENP7GQuLIWgKufWN5VoLgvl0H7gbAfL8FVAedRC+78LyTQ0IIKADh/9bAnT9v/WlCdoAlQM9DWUCORPxHO0K3+M28FX3F+\
        IF4Q8ApQsQ+Yv8vtvY8LzpdOk8/7XtJPBmGpoWcwAVBqIE+AEr5Z7nXxX8+inoP+ra/+L5kgy9H2cQV/n6BnP6eBBkFTkQWfYL+tgHP/LU+/v7\
        aRavGXYLAv0E+/MB19VO23vuvvqyERcWDhrZDTobPglz/YbwMPPC69gF4fLz9cAKswfUBJ0I1rWTxdXzQLQe6JMrXs8Q3qz3Xg0m8nsMRzhd0X\
        L1UfQck5i8Z7Y5tBir0+hU7iUB2gefFvMLEg3MDNMGsvg+/3ERpQXVBDMbZe3O8TcNz/XYCzUZ8+vp+AEQQN8F3err5wWV+17g9O3z9n7jmgQZ\
        BQ7/+OrSBvYF9dTc9wUM1QhqBB8IewHY9YziBABmCZkDwhiYF+AJvebB3esIpiSqHLX5ZSosI9gEtfsmBdXpbAwC71/pC+tg8k/0TOJO4eTr5v\
        X3+kT2TBplDbQJ9hNd5uTVb/zo54nrUN++9ivhmh1iLdr3ad/r66DeHPVT05rptA3OG8caYuK8uprF2RJNFlYFqxJW+sDPzwMtEFXvSe+o+a/1\
        pRe2Eef9pOc29ZPkCAiWAt0EvgPH+88EkAEkBUIEA/TT2AXwj/W7ESP8LfY83Yza0g47EpEDBBBu7sgCO/zz+RzsiwCy+CAEAgLXBE/2MgQRBb\
        4OqPQbEeQiTPQ+DAQGWAnfEbYg0QZ38xzne9fbv93SQRo4+iPpLv5V/uDyv+8o6db1KOQq6Ub+7vb46onudP7VAlPk8+3y4HP5uNG16gDyHAaX\
        85fovx4RMHAZINwmyOvUbgCo3aHvOvpmN3I3g+nn8PXnCwkl/DLMzBP2/4sQA/DI+GnzLe1vDqcCpRA1Alzxcgv9BGkH+O40AiX5nQfB8Y/8D/\
        zh/TT+4u406p76WxR4M5QcVf2T/Vv51+/5+OT9LBWx7EfoRe/eA8vxN+8b9ZQAHwnrCR79svbU7poKgvePDpkIwPW/DfjrYgBP/4j/Z/AkArD9\
        1ARJCosBafT1+1j3YgXg9Dr1Cf6nB+YBZ/j9C1AIgvauDNAFkwoWBhQO58BvQCgnwMfDU5hm/d+tPiMvVQ6mIB0uOyPHETwgTRHOFo4lNfWR4b\
        0Cn+Eo3/oLPwMR9NjwNgEm8L7wnfsdAicXBPNo9f0H0PoHAyntG+3TEMT3AP6N/wsEGgx97dHjCPtj3ITaCQMIDuf61O8sB4cAD9xwEY0E398L\
        D6gO4AJI7M/y3vvUED73ovrd9ccC0eseFM39nR8aIXchoQhJAfQO+QiKFAEKjw+mB5jtjQaXDcjydOur3TXkIP+A+KL58O1o+OkPM/UB7ObJe/\
        4N/mzkAvZF+7v1+w5M9//0SgHp4QvfiRnLHez8QP6PCAcVW+WUAy8QmRQZH3UXsf37CiEEMRBZEi8LCRVKFIsBpBfaBLAJ2/Vr9+PiwRJo9ggA\
        EPAJ+f36DeAk7k7yGgot+SEK5vsk+UEA7e009H/0BBSnJWIOjv0b+pgJl/vz/e7pEvrZ4H3tyPeU6RT68wE64Avu9BHWDif91/P17HQRieNs6x\
        DWKOhC/uPlLCbfGoALFBZ1HfIJA/3GD3oMZux25sj4TgbEBmrt5Rq3B9sFMQWl8cn4+elt+FrrqOdO+7f8yDCs/RbemcMb/CEWzot1+u1GMgVr\
        TZs7YQ2uEy0T5CAw7B/dfh2T/9/jZM/9nN33sPMS937x/CPlGqD9LwqACtf0FeRp5hbyqQWE8Xbz1BFt+0AAP/hcIMQHrQNqFDv45djq75Hi5e\
        Ntxe/VJhJN8X3kYRx9/uTqY/GsFQQLg7qwS+ALkO0649vaLYyqriopP5bi0PXMN64BgMPnFNoydx8D8QV60k/50QlrIQHe2+rZ/yXHWOza+rHe\
        4uDt6ier4NlU8ajdAuhBAkAIePLK4uTgf+0U1yn1fwJy6XEL0fv0J+MrEAH+Etvzv+AACmEkiidZG3gexg/6EK4yKxGj8wrcDQsx/gvkVgZ8Cs\
        bONfwfDNX1JOjDDlzorN/NFi7on/Gl6qToPuBt+ZD7Yu/U+qIJbwW8AqINqv/0DG4Vwgp5BF9BhDFgKffU9N6wC0fZ5s75y0b3gAN09B4XHR9e\
        M7QNOiLVJ30GQO2ACCISBRaMGZoSttvG7dgF0uPwCesbehmzIH77ge3+6MTL1uVg+OYcMTFMHWQeRgeOGSoUIAD/67rgLv/b9lnobPmc/GrvJA\
        o1Dm7k/e9mFQLmrfKzEkQW7Owe/VUScxqH+6coagv379P5Z+sJ8L77WAyb85AQgvyl48Pv+RLJBwD/fhKLKWQEjg5zJ2obUQ9lEkEoWR36Efca\
        ahpBNM4zHBdAC2bzTdiuxYEB7/UE5nQbUCB2HUr6rQA0A4okXSNzIKH3ihgOGLToUOAf8bmv77r9u1UHGAVW8zrw7xlRCn3DOrbJ4aMPMuE/9P\
        IA4/uJAD/pTucG3ddJOiuLAOjuhPia6BEKyyPGM0zvwwhU/b4MN/5UBwX5mwLI9HMD2OQb53oGsvRS82X8M/9xBm4A4f4R//HXlwAjEvX4JvIC\
        5iksZTQJKJkGzQXd6AESpO2k6bkSvAe88dfxmgYK7l3ZrsjS1H0uZQd+3ocCkv1i7un70QEF8DwjZipFK1rzIO9WAp/Kys74CzEZzPoILGnyF/\
        Ej7mfsNO5g8NYMhwZG5kbqDfKmAAcK+QM0AxwpxydjJdAT9xrGIgr1F85B223vTeVX4IPzxveR/e3jxtg1zxwqjBB5DAUQZhGc/6oLjh0hE9T8\
        kg8UBdH0dAYa79z6DeZ539EbxxKtB48ShhmEDS37EPtj250AbAy+99PqU9EKAWIS0/PeAsAGZQq+Jpj/u/rD/sYhThA0BbzyXuyj6zPYaeDH1B\
        b19/bV4tIMQivZI64PfwD+FkjxxNI54KgmFCBFIUL04uMj0Iz4+Pdo8ArY2gtAPbcO8xJZA8z64/lb9x3n1+gk6bYaOhOWEJH4s+Yg3ZT9/QCd\
        BJ0fcxqYGEIAsPfE+53o4fZP/OUJBfnd+RjvcQ/T+UzuMfAvBpoZDQfcA+nZo/C69G/0xuO+ADDhkq87ytIKkNfi2sLxWgoJBkTzVMlw0tsMhR\
        RtE8sGZAT/ImUD2+7q6VcX5AlfBYICviSAN8gABgHD/MsCZv6d+fneogvuKkb7vPFjDV8SCAySEYb0FfX96vQH7fl6Gl/mPPkJ+Snk8O1NEzb4\
        LP+I9r7Z5/asBgv7lRKULiUKxgzFGPvsxvMrAVsZ2vo19lcvAA41GwD5Tv0ZCPratfozH6wanRAg6DLo69gpv7L1pPZk6BHc7AJAFSPxaw9BOA\
        0QpyHzMaryFw2TGTq297cW7qYJVtbAAJwK7xBuA1n5xiNNBzj18yHfQ08fUexA6p9YIxZr9l0RDDoyGPT/bQAX3MjZwg3ICCDEfuyaH2UArfrU\
        E0zxkOBZCBELFwUYHyb459JA0U3BZstz6+0GYe3jC1bzEOtw99gG5+xvAbUTGR8tImkIzilP/Dzoqx+BCvEudxAzANPYid6H76+uWdlp1KPIwN\
        mV2uRDmBlEBpoNVisdA/vXyhOKNt710gpGGzrmytuD4CsgdRRoBY8M+eZf97H4Qwv39d8iaFaCYbAHrOx75dTS8v1H7WbWBwdZLUH1gvv5HKn8\
        0+fgB/YHrPodCnviw8Q1yWPapxjtFL6Zy9srK4nh0+zN7mvUtgqoBpa42NgU9dfteP+uD9H87PQCAZMmIBxJPnv/RuX738TiBQNz9VPChfLS+n\
        YLNPPB4GwZRybmFFXohftAE60dafWk+KUr5hOHCnQe0RAiGBgMAxCtBl4Zav/DFtj3Nf5gAhObR6BtlWiQUo2FrSi7PqbPvhTnuPN3AAD8zu3y\
        9XMO8AX7FNn/tABc80MeKAyV88IHo/lK6ewDyO7SBgcXmRmFBzgEDvfAHCYO7PMIAr/4fgiF+zIV/RipDFr0XPLaCoX0yACdCvoNnQuLExLil/\
        5s9GT5OvUWC5z3/QiQFn0Y3yU2HwEVog0I4XEngArq/nIK/wVHAO4mDhab9nElXxNoA97qD+aiCO/imfIk8F0T/ReaE/EiWBO0BnMPEgnS/wwd\
        KAA7FAnyEQTV8vQL2BaiC6jpb+3s+TzyVQXyB8oK4vx2EAwWPQ+WJLgFpgfBJhsGy/Nj+2HyB+Su3vEIIOxX7qr3dBHQBq4SEwn19bwZiwBGC8\
        IZiAGpFLH+uQ/oB08hhxPOD0EYkvUU6XgcfgM1/jQAIAFT6gsAegNODr0XZBbnEoPYdtjL4OwRAgttHSELiAtmEl/8nOk+9U7s1+KB+wkWK/9w\
        9oa8c9BPuhekA9s1wnTOE97hE8IElg23EO4gYSjZBxUVETJNIRzdu/hK/KbIfhJpFXfYpOU0ElDhiO7I8pQJfARvD5ID2/z7+yP54Pep6VHZqu\
        4U1tYLB+1/+Df4jOuB+z0MAwSL/CAJ5hH89O/rIurM2EXcBAeFBF/2RfXn7m/Md/ESD5mfdNfzAkvSI+EG/gHu2A+K9nL3gRa2Bc724wzmGZjh\
        i+q96fPn5/D886oXARI6AOgViwCB3DQAQSGPD1MM1BSBHmHcIPUM+4LlAw3fGtjjFuae+7P1heiy/wDrV+Qu/MEArvZQ91kmxz/bOU7EP/lqGS\
        Sj9MWh50H2vw//EM/caQEeFlcLnwlrB1XlLNmEBR0RnQdTD0QVZg/TFrTu+f6x/ujl+RLZHIPizvQn9rzXCN0A95Tb7gqNAon8FfhY6ckBd/RH\
        12MGtfq58dQMmwd/JAQFoP3OFIwW2BhRExgH2gxaGRX2KfSJ+V3aq9D/4mn+B/S16wTmtMCm+G7cusl4+DDZ2rU5/l8e1vBPt6YEqubY5hE4K9\
        Ad3ekE+gMzGdwDShMMHzr4mwEe/CoTQR5o/zTgLuze1dUDePaj70744fVRBXMKKgKjANjqlfrD/rIECgsHAMoCGAELDVgtsPqjBjv+4vmY8YMo\
        yxo7GwbMxsDQzKwNY9t56dQLEeol4NT3Fs0ZzrDsHfnT9pEBl+gf/XwMjwZTBVkfR9X6xUAF49xVx+8OFPnkCMnty+5D4ejoDdqb6Z0MEOta3Q\
        jf2P0XBD4C4QvBBt0T+wH/Arg15wrR6kz589yW3wXops6by2r4o/ck+AT0mtXL06MKh/eZ8eAEigD1DJwGz/UA9hsC9ghQIfcK6dk120sCk9pk\
        5q35Jurv2OUREPvVA8oKseen6z4FS+T0+M/JZP9qDPbyKQhMH6zDQuycADQSxSiIHZ4C1/qQDKDE96n/w0EHyvwO7F4azx8FBCYIliLkKjTVgM\
        9YBzQcXdd7wrxATSsuAfnw3sLKzgsNMCIwDjP8JTI5PPACAReH/xPwTPdc7CD/v+eC/XrbR8/mxpi3NLx2ztX7G/LqB8vgHfQh92QK+/T9750k\
        6Q+t/FLmishWqbbzuQ44+/jNDANMOxcEvuw+31b0jvyJ/g7uHPOb+TrWFst/2KUML/Xl0dIHcTAUIdvyK/sz8aUi40JRKwz7fSXPSyXhvtSf8S\
        LoW/RI9QEAcwuyCzXoD/An84sRZS3wICkk1yi7MlcSWf1K9asVCv5P/vnz2+HxBSjyUMYawJ7xgvA5/YEPhRbzLt7hQNKN02MbbzBMKmTo9f+w\
        Ie8C9vY9DYrPDMle8MXNe8ED+I38Etom0JcZ8RxhE2ADKhacJZIl4N4MynQoowlXDcvawgc5I2sC4PMx/0y9yrei5lHnEu4hB20P0AXbD8LW79\
        Lc5fgdQS2fCAYPSQ0e+mrHJPkuA10KvhwqJozBAafQyiFLLSdzIJzl+9M0/gcXViC6FNrdjPviITPozeQ09OncfNel46sEBgKRA6T46P6z9g7S\
        xO9d5eb0lP/GATP7uRHmCirfV+p28Q0OLAcJEZkBlfooEx0Q7RSNB1brAuSx5TgI6AOVCqTy3Pn4Fdv5+gZpA+IcmxckBoL0391m9gQauDGdIe\
        XpOvUb26cpsSuvC1HDa7b7xZAJuBP/KXYdaQqeFFHfJQQk9+bf2fczHkoGhgAeBqnQ1vetCV3xce1g8C8P3Q9LB1bnuO9KB0IZlBuWKWTmweqo\
        +kg/OChoGtYNTP499mAz7iNQI9HhGulG6bDdHtNK89veHsx92uPEg8tG3n76yu547avzSBo8C5zpc+2kGAvkfurY/HzYOcLjwXISOy2nJbPgF9\
        9y3mT44Ab5843xgPui9/jt5vY7Aa7VC83yBtjlJ9W+6j8Mvu6jAJIfoxtA99rxx/LV10IRtA/XEmMT2g/aDgMTzx41+oIa2hFNBcAlPg/j8Ekt\
        txqJEBcddBYxFzPNbsHW3bDeEeJ2B40Htfb3CZQxtCK6FDMOFRLpCL8qMykEDjwBYQikBAwRdf1p+NALYwbEBnvroseAlt62SsUtruXDaNLtwU\
        4AzQD+IBfm0hQ+LsX+RAjqIi76rQRkAuEWavyk5ZoRjBnnAvj15sv3x3TluLymvk/27dnIy+0HRgdz+achYTpLD6cnqiEWDiEEHAPt9kIa+g8u\
        DI4MQA6MLQrlLtmx7nTVFMJa4CHhYN+bD1YS2RhKFOb7byG2IaQR/BqALbL8+fYT/OP0Hvt7DK4erg85G50OhxvvHC/vLv1B6Cb+0fa6A5oPdw\
        50EfAUpwMSF3z83POvDHAD3epG7ZMBW/FD1Vvv5+5t8F77JOsz+KP7/Npi3f8amgGWAof6NATuBvX/WhJSC+oDUhaTDyMO8xRl58TrUN8Sxiv4\
        X9atvQwqf+dW4JMgs+BK1uQyO+FJzx5OyRSVBEj1pOk+8gIkFAAM2lf0tRLdEmv02xnDArDt0vhABikDH+iS6pzaFu3K3lv9Kfqq7MP+Bgy98m\
        cTeQlqA/gCpPMT9lgD5Q7mFVURigp2DtUi1hQQD9X399gj56cZTO9g4CX1Ie0d86o9uQar5usI8OiqzMobE+Cj2ITze+Vv93noauU87owBOgDf\
        CqgYeOAJybwaz+Dkz24oZfPL6In2/vYi2EjlW93L3coQ3+VH3OjvmwBXBlsJawuM/nr/kPkqBa7laL9wytTrdapFxrQITeJlxPvjh+AwBabuLu\
        +T3rwBs+7P+LkaivSj/fUGcwy3+oIMM/oD/FoFFv8g89cDdQfe/7gLIPZF7FYizQpvBvXg2+/XAfbpkOcF6kYLXQHa9pz9cPIQCKwKdAL794v/\
        P/5Y+Cb2dQX49ZUDWvh6Ah/9Ne+B9Br/e/fN+acDagUr9AIHaQjEAB0B0wEZ8eLxJwaJBQoHSAed+yj4gwbU88D/evwF/in6KwcE8g79gPrHAY\
        P9DfDL84AMqP3TAGwErPcS8GADLfzjAZoBcwvu/HnxDAjV9WjwHvP3A9MICQIL9Zf4zvI+8yYDGPMj9R4DxP5u9pEApfAI/AH5WQF6778EIPAc\
        7bHxwwPM9VwEs/Bl+YMF3vzDBkn4rwg6AZ35Y/t36y30ewBW9c7tqPuoAiv5C/si9YPwhPzx9z346glZ79j6jwSqA4r5DQOu9m0G0Pc0+B32xf\
        qO/wzoEfRD+IcLWA6M9t8OZAF0/r0L9ANH8roIF/IE8t39Fwwi/UH0N/HW7wP/QQNn/E7y/ARZChb2YAY89rMIMQCz8ID75Qd2BtT+0gKH+04D\
        aPFJ9u3zL/UbBVkhq+ZE8a/vLQEnEGzhtt8l8/L9xwuhCgbbSgnW7+W77rnzvSMEhPUBCIpAMy4TMvIjXzqsMugUcPURCecPD/7rBUoQeRRaN+\
        4NCf4F8r//Duwg/HgFjvRnFDoFJiQEG3AQ8PnZ+OrYhs9gxW7KgctWwwDasMBjv0/Mc+IN1DUeDxICHzQJmfmj+l7aSNJg2tlLsiTcLips/Sgi\
        99AfBP6C7yzI5cgosszNY80IteaGgKiv0fsW9ROk/Sn4U/gLHIfmbvivC3cZ0ftk3TMsTCo9PokCCACgGz0cf/wM4azkKOwy5GPXqPgs9gECzQ\
        Gl+2rU18ic0b3ke+VG7N8lwxp/DRkYGRWhHs8Vu/EZ2orplediysneKMhLyOsBYfFk5Qn4qfJDDJvk2uzO+pf3j/gxBrMw8/4ZDmgEOPw0CGvm\
        DdBL5u4MZgYDAHn60s6K1VEPVvboHRI02FUcTR8WuwwGGEQcDArpB7IErxP9Bu/8vPDT5S/tZP49+KcbnxzAAUEQqBBkAE8dxxwSGD34CPQL2Z\
        b3gfLx+v6mcqEBgMHsdfD77Ybf++Zc4ijS0u+g+YXzN/w79wbaMM0dx0/JQNi8x2EV7CVBECT3eQcJChgMzwR2DYcTWiSNGF8KpA3EFWcZ3Qtr\
        HdQA+/4U/Gb+pwMo90D0NQvrCgXuPPfZ8FL6cfab9d3gbAA291ToFQY2BM0kYyzKFgcqvSPYNFoSBgKHCTXsDPTe9SMV5A0F8boOzgTu+WToMu\
        8t/ZwIVAjrDG35Lu7M6zIUdAPmATAcAxOVI7fVSeTY2CX1P+175R4MffB28FYA6wOwCy31ovllBHT+wgzBB5vx0+yJ8HsPBBX1AVoEQv793pgC\
        sOf76Rrzi/f/1aUAmv4g7yL/zPcCAVPs5P369+P/u/dHCjTww/n57/YQXPU+5Rj35AIK6AYj7xmKCxX7PPvc/r/2dQihAFDQt9L62ksblxku/U\
        67gtbf3Q4FagY4/IIkQjCfDX4X0wPk36YjBSUSNxII+RAd+pM27Dh7QETR+gCCLa62KPRmFPq7/OYZElLnWvKM3NH+xuiB/v0FBvh3IU4PDSUN\
        AtYW1yGQCvD5Uehs2AQOlhA5BbPdP9fh16j3sQhj5jj+1xEQ/P0K3A4y+krte+z53T0gfBYIJa0+VyoBKZof5P+U9a3p290bwaDsPeqw1Irj3O\
        yc7x/bHeNw8g7VkN7b1s/D58vd2lj96wSH6Ib/piDnJc/g5fhyILepZ8Q22WXSldtJ6DcVkR3ZHWXUFc48uLoB2wADAfbeC+TQ4oH9pANGAzYE\
        /ghY/qwN7Qqd/Cjv7dtf7Zq15MxDxJr3WQ0pDBwE6AyXD7O1Dt0G2x/up/hb/mn1RAIT/6ALkArtGCsNIP1kB+f1D/3G3LL2B/3G+9ABX9zn+L\
        vyXATjAP7tBQ779nIHIPDlyOQNjvUoBboQgRAUCjX3phl3L1sCFQSODVYN7ALuAcsLmg9wG8D2j/E9/E/vqOpX/nrtVOb1AQDsZa2O/pHsy9cM\
        DS7aMch5JIAs7wP26Sr+jvGjyz8UowHC39b1uBHYD+0FKwgbIpIGegn5FXT3mg+HAkwORP3U/20PXBG0A+D84Py2BG8NXAvhH7QJjAtRFdfhE9\
        9A52r1/f0b5/gFl/tC+DUp6xyQ7XsguQTU+EUJ/g9d/rYkt+z1EVYOLO+SFIkOGeoOIs8L1Q8wHGUF8Our7XorYh5rI+8ER9YJ+F761OTIGzPu\
        FezdO5nnYOR30Ub42OdH9Fnc8dPL5yD/LBCW/EkIegrpHo8R4hadIzD3X9xB0+0OFAi18njrFtM8yuL8Zvyz/ef5qdy56KoSEfgb3NP8LQ/8GJ\
        sBnw94FTz2cwheJi8Dw/pl0osdbO9c2Ej8huN6xLkkWQnFB5wTVRG/HXcXMyS8D/4GXejAxsEZbjSxJeOwEaza2RbpHu407Z8guRTSE8DfE9iG\
        u9sP5SfbGWSipaAWtPwsKzd5HDsqtBYp7n73m/00KOXX8tri5h72FiFvK4vTVsD60ODd4AGVE1ALFO4u9MsfcDCsP6gE4tn+y0bJ2tYr2b4NFR\
        q7CXD16OxWBDfypu310dol/y99Lo7ZKt0X5i3B8w4jIK0Yqfw96l8J9izYKDH6A/dL4UoVUBgTHbaorblJuxUk7CGwFS3eAPQID7vGasmC0Jjv\
        NPM//msJ+/Nw2kAZdSArQ0f9UAQ943AUPCDrOHcL5heBBc0SRRLiBJkDh/w5KlrzYwof/RD2qN5+9hkZRBDXILAYZ/Cz5JX6AgIAIqK4D76Yta\
        LmkvIs75z/cQWiCcfd9eRI8trBDba+zxT4psgSx84nuy4/Gevv0vCQ+lYCsgkkDV360hmYKCvXr9fO3RYLghLZ7UoUKTCfJEfDNJIopIjWuP+K\
        8FnU+Pwq4arc484+/UYRKiaEFu8a7Q7e9J/khOHm7IYZdfr2BLz7OfcT7VX/s9M/rGPlffeJ1VKy884P2SUmsPk8D6HdzudmBO/t4/deGI8VQh\
        8YA3T8Tflp9DPocOiD003J6+zb7MkpKxFHBSb9rgtl+yUmIyWy/171bvXm+MoDG+ps8/zb+vFC6/YEgtzZ+mH95cBMAI3yQxClNqkRbRezLNP2\
        AOao7ZfzfRnzBUDbZgFI2Ua9WcyV9Wg38DDfAdAWNgz0/hAFcCTtLY0I/i7hDvfeS+/g/67ZgwDMEX8pthoZAjv9lwVIAEbayARkCy0oQzes/f\
        IVZQGZ94oBb/Vy1obxRNr06QX71woU+In77+8r7LIlwx97C+ALJQYWBdEGoPnFDO4sUDGSIRr2v/C7+hDdeN/D4Sfo9dYc/n7tcRlfEtD5tALp\
        EvUM8i0iLODcjOIX65DZ89On2YgIBv4IC1LfDq0QmXze1AEeDWnKde+nBErj3d2N8MEgyRtWFvQJKwwL4e7oIQ28He7ZOeTp/kQJRyDGJ7JNgU\
        W6JAC5+MTy7Kn7dd76BHkPRjgzQmDQZ7U1yTfTX/KV+i3wIfjEAX0qAhznDYAAFPGM4okKo+/j3ZwUXg0t/1sE0fIV6pIBneMJyyMkRSZVBRoF\
        tvvL7y6T/eNhXi46dwvJ+GIAJvtB9ObLMsQZyKfg596W0Q7fPecgCEs1fUS3RMmgPpJmy/rptfSiD8/Sp7MxwtEUuyGeNbDvxOmgB1sYIg2u+V\
        fkJe5UDH3f+vPmBcAVg0AjKl7s0Ojr77ngyPAWDhbQPdmg2zAetSShHTADTPrl3J/60f7VCpLuDdfk4qv7YvHP6JkxDTH0MCak3sgWwBuumqoc\
        vGHfwMjcyRQIiyEhEDH8MvkFCoQOoR2pHoT89uc54BDp8d542ssan1ziRV3lpd2556nbL+Ey4R/uSwA3BaoCpCQ0/ATPM9tf07T7Dxm5EDvudO\
        /D8TnrKvmFBMsO4yeiKbUWySS9HOu+ddH+0ufOauTt2lA2CySs/Hg/XC8BFEH9z/fDAcUQ9zVIMRPLOhEiIDQB1/J0C6P+9eOB8A3v0NOF8Hft\
        6dyg/yi2ltCC4B7aR9R67lrv+Op49CHyYvkU3tAMlwJ1AkUj1RhMB+H4vh0+HFDTauVJ7LHkm+z7BYfZSABbBibO282b14LP8dgXDocbXSDAIy\
        Dx6SAqFMYCFR4nPCr/UQgiFr7dtuWA5fMGMhJ+GOEdsRb2FSzZCNra3wMGDAmOF7gaeixEMBLhURmhEy0F4gk5Aj/zVvRS8ubE9uyd65zVXdl9\
        3XH0JQKIEOHUGgfxG+bwcQJf600R6AHAFJTTmOO/84EFNxus9JH9BwQN5e7pb8Ozx6r8rvGCEKf9FwEVJ3ri6A+5HHALatyH5JLtnQGWADrwCx\
        fEEOYQuQ2p9xoTb9OC8HDwZgh2KLMh1Qn6DzbdF92q4Q8isgO2ESTrSvHx2R0bQRw0E8rFY9mS7NUGyvSU7L9E1kHUEVLCGd2C+nkAjRBy+/0Q\
        hiSXNP6iII+Pw7D2cufb6sEFNNpe8NIpojS6Iv7bc/pu5CjYssyRtFn7RP/H/wrrguq722gf6w0U+kAlTiGrEVAINSc5OaDlCy7PaS0lKeTF3g\
        zWbe/j49HQNMcHvqz/kPQH3r0E4vMq/iRB/jcuLX6nSahx44sACxA6CbMJ0Qa5Kf4JUtCz4PIOyRDY+qYUm+Gc4IfyQ/IXKO/zzfuH8ZIeliF9\
        AvnTC9bN3uUHEvE+4DUINPEDEZ4fmjBVD13zqASEH7vs2PwQFEqpSKoqmEcT6PplCJlBHDpSIb2mpruZykfartnAuA37V9xg47oebSknIm/tFu\
        9+CCn1TQoeE8va6uRU2doAhfVA+24wDEruOEkFnxKuHMkaEwZ6CybwEtHt6jrdlOCb55P7yAEd8VoECQIEDvgPDhbAD2MV6QGS/4gbMR5V+kfX\
        b9qB2NkI9R/QFkocqBx9MIHkRs7OtuEKRQqUNOTzV+hz2rjRauFr4Pns4+Rb6EsjChlYE/gTdwuoD9XvNPx16AUEDwC6+gXuvP4750bq6P1Z73\
        YGcgifDxcKgwm5EWvlRQM9/+Tm8vS7CBriceom/2bZpdv6/CTxGvP93dr/qhHFEWr1FvjsJEQQ1QTp/pLmCQRjAlf7Vgib/wTpvgD6753iPAE/\
        BxzdRN/zHinH2sTw4CPw5dztxFARWP2lGCvuaPns6qHdOeq/7ZMJdxkp+yrt2+z37aceDyIVElziSeVLBnHZeMY7v8rMxdyz2x4CCvMfF+vuL/\
        hr4K/iLNbzzZn4YgxKBcb5pOuHAjrsw/B38EIACPda8S4QGQTa/jndtfVu3nMGgBIg76we4TX1O98H+wb1Cbbh5QEaBA7UmO0M+Pfw0tSr3xnb\
        zfwbDKr85+sG/6YFlBhrD9PiKeeSzFnjqfAFybvTceJL7agT5usl0sBASx6T4KgSthEL+sYUixO6B8jukA8e+x3wpgAMDVb5NOnmBWnp5ve4Eb\
        f+IQbMGngXIhK6GIEkvzQ0SL7sauJA+70YnBDVCwwFnxAfFHv2zfcz913mPMwK30jY7PcH8DDB5AiU9VX9wyhiLGIKozIdRmkFvgOREZoZygSw\
        8e4gsyRc77YAVeCD7EXtaNqI7g4Iq+477oIEEApJBp0p3QpJ6qkshEc8OAXjo++M/v8NV/bS9SD07AEq73f7m+589hEF8/hKAbz6zeueBT7v0A\
        ZlC/ITPRymEGUfjDKkTTDol/i5Dov5R/hm9Mr90AxgEIn1/wNkAKQDaBq+A/kHpws7ANUBsPPm+DsDTyL/HT76BRRzFwrjHd/g+VnUZNqz4+HR\
        +NRA0eXbldfz7OThnMp2xQzkK8gO7XvGq9277AnLANcm/kHuF+de8kc8MSMQItD4/Q0o6aXHGwA+AkHWbfIS+FVDLwvj1UhMvzkpFTLOuAHCE7\
        Py4i2eCzDY5wDMIvaqt7wV7ebnm9lu04HmnuAw99EdvRX3EoXe3dz74ZjSXuQd0ysPcgreC+f7AOS87BcX6vB35RgUMBdABPLfKRViN/HWxv9R\
        QqHqi+Og7ifihPrRAdvfINnA/BneQscX41IQIxQg/CQJHRn1CdS6R9r2+Qjd6fw17xjWbd2l+RsMHe5Y5xQwehUY5o3qjwRb/ubDmvQ8LCQF8S\
        TdCV/wXf1aARHINdeC//z8f/j9/xrrPuSw9s7+Rg1uEOMH7xk4Hx3q6/dmFPyht7V79LMbWxJoCQgNlzPDLJPuZuiwHKrb87sD4+jkDdHJ168M\
        gP6v+Lj5ExeuEyrnahN3GuzLrtbD64zuFxOsDfEGWy4KKlbzVAGb/jH45CZwHxDgjOIM8LBOHvAuK+05KTAV4NoXoBX/fxDUIsIEFSUTOgIbwo\
        zkAPBOKM0DXxsSDFYUq/xj59kAh/G/ALbxl/q3+9EPjPh3AJEPGRAZ8yH1WBjQAQTT49ww6X/yP/eUA6oGlNqt6/TSftlW7FbjpuxO9UvrmAon\
        4LjtnfPP9DkUgRlh+aj9Vyyi+JP2qCSaARsi0A+0CUIEvgU0ITsX7ALPE1LlmPs/4sP58+7F90/8PftBBNL3gvSJCkESLDJJAZP/hApE+Cj0qQ\
        T0/4EA3P63DTMIzeovza75EwPiIwX4iAAd+kcG0vSc8MTyhy2HACzvhemv02/+U//CBR77p9r40CDhsPQ0PCbyfvHi7i8JLE6MF/D/mReAFekM\
        DB4M3wcDQ9Ro7BrxhgZh94T7U+LnJjfyshzpJjwe4BCg28AA0RfGHSD3cuZUA5QMjxpAFIkbJA4Q8EP8GfcOFD/6GQb8/hv8iuITChT5yAXqDL\
        L/eeRw/23kU9ub5LPrOPpk9XgGaPfa5zPnt/MP++Tr2PEhAiPq3vU85QP/wfiyEuwQ4Qf5AwkUdQx4IP8DyxvNFz3y5hoZ/0rwPO8XEgYqOSCr\
        Fc7pNQ4Q9yj2Yfl+9Pv92vxcCD79ePaZArI6uClV/0vcSAKKCu/uC+11BNH8RwIx/FwT0/EA38PitvvQCYP2Pfpz5tvslveF9RPUkuorFlgTi+\
        HG3IzQRM1mGJEau0NRIXbxqtvlLb/t1/Na3+r9ITVTBTkMjgbHBe/qZhEF+qT4AfqS2SPZMQymCTAL5+Np7mr+q+6L8vICCAkZBQ71H/F1/Yfo\
        +QDL3oPm4wRs4U30EwmnAMP1vA2YLU7+CPYsB2YEjQAVAqgEfewtGpPwTfa++IgXASbQ68b/zAKl9Wzu3+X12fbqyxID8T0E1hTf2QMAJwV8Gg\
        HYKdwx5RT/YgEZBSYx1+lW/D0DSAqx5e8djCF4EXANqBCM9AHjneoc5RsVAvC6GqwOn/ki6NwR3PopARr3tPUM/dvzO+J26S0dce+oFHABr/eK\
        Ai3YNvlC1iIABOdHGpTQKO1gEJz1EOqcDZ7OeO7k5GXs2PicBFALwS/9QGMdsOtAE7zxZQtvESwUNSaN8Jkmhx0bL/D0j/FK4+k35O3C+Djkbu\
        4HGZQmVy5D9oL+9eKrJW378gSq5eP2Uw6C7dT3SeX57VfZbDCoEoYggiLX4UsRIO7d7F3Ib+nyM54JSflyB+MGYPbEHvsHDe+eAEgB9zt+/Ngx\
        HBG1BH759BDIO7n0sP308J0LR/jGB08ViiwsEtUE/gAKDfkNXQl5IxkUqQSv9wf15Nz9yO/hJyWicV4kY/Cp/jTA39tvz1/4bu5q3WDn1vElDM\
        3z4gq5D9f5VOYu9e/uHge1Alb8X/pIAvARcgvbGZL9zh66Bbz47w4aHO8oiO8S1u8KeRrIQgonAhXa1n38AvlRBjIAHfaw7+AbF/sE+lMBr/Js\
        BwbNmbuVykUSePTtTusM3QJlA5XtOejkAjn85N2q6me/GjNQT48VH/nL5aTZ3+dg/EPtVi+L7mUQ4M9/3AcgJd1+CmUUj+zT3pYWgvIACdjxcP\
        RlKPv+3zmp9P8DEBDoDBr7SggUIEX9tPU88nITkgVyGuIGUuBtIdsPqCGmBm8qJxYUBTMKWwPF6j7T3eV75tAJNgQY7vfhXQFr/L3+s+x+DU7c\
        y/FM/1AdDhKqFOcpegsxAOjiLys1AU4hcf2B/7AOdgt87FEBHvkJAMkKSATCBQnxEgElAH365gE6B/bz1ffCBCoTy+0cJOoYu/teEYb4wehi8k\
        kIDw/9DU/rAtfsF4XM+fLXEuf06ezrBtD+6gGF/dHgyAOs844NZRm1KXsko9TSAgfNcPrg/M0Ht0fOClkoUCCHNGX92TFC9J0/KvNS7I8Hgx1N\
        MAMQqQx79LjTgOxnC8kU9vb88tPkVwON3Fjd//Il8Ef2sDaFFwMPNiQb2YQc/3+RXjI6eCpjINfjvbrdAb0A2e9tEmwxj/u5GnwkhPyCEJwaxP\
        2AJMUKdwYOQXAIaensFhsSgNsiyiwHgPH5+VoFkRIpDwTDeyaoDAoCLgtON2RBWfTQ90gHkhwzUlUFKuYaHAP7ZSbE9qUwghENGzk7jhI5CXfS\
        wBf9O4LJlssG9nYHxvGBBiAKbxdgCDBYPTJKKfonrBbBInTjds2G4N/MPuDl/MLsQs8t5PfZmfvO81jlROxYAtA8siL6QfUTzfIS6hAF4A4MFj\
        vyEPHMtlNQVOBQ9Fq0ANtmDXYLJBct61k2D1qpPzQo1kU5FPzs2x4/4FLyYsYKv+zKFfUV77sHeNeBD0cKQQMdGhkuFzPwtOzUcs5JCbEdaxKv\
        0RfzwBGtG+LqYv0D+UYMCuSp1fsi5dtYBd3w7wboD3ANpeeUDzPEqxk7DwTbgTN76KH0S/MRC8H6pegk49bCcx2iMJ7Xvf695sESctOk6AAbYv\
        p58X/4oQ3tCKLbDzfR6CPXOftp/KinjPVQ1XD21R/DC83Yzura7oogaMekx78DIxAuBDvxZv+RAtry1gpQAdD1uM4w0mokjuWDDqzpJOtL/xsA\
        xxBF7Or0c6blshYz+siD9a0JtLSU7sMZOBZW603o0MFLE1Yq77y6D1oIV+hB+2cHdu3IKfbgPa785jhBy8IE8hn4gEtwDAuLQzS085rRC9cpUo\
        2QVBDsH/TqhKDmEDj1AgKm2c4IhRx4CG2p6s0A3yXSuhBXOoetpvVD5yj/KwzW4LIGV9ql4IcZjv0QHG4GPADKDh39YwBaE4AKw+hs98/1Tgvq\
        8MUHGBgG9xgZ7fSf9Cj8QfuSEk772/p/AfX4WQV2CVYs3/mVCr3pCgmMH63t/wZ7E978ZN5+3kXzBSRY6jExghANAxny//mx+OrvoNca2N4Md/\
        yV/fT6OQpPFVkH3QdPAJoHgABt/WcN0ANhBvjsnNwH/YgcGez6Agv1dwyBCp4aswUQDDry//coCnEGFfA57iL10QKS/hfgns1DKt0PV+3c8A0B\
        jt8A8vj+iezi1rYKwOYAC4Ipw/EjCy3rjBsh968BUPdz6e4AbRNeA5AN7fiZ8VkOFucaBJ37pQh/BjbwmxAY8Ij3luVD/tbulhzk84H+5f2X7r\
        LwXvgwBV0NDP8r4N7/VBBMB7/2Mwk4Exv0LwegCFgQGQTn+7f/LwCpD3MVYQvLBM346vPmEVkL3g59CSDyNABI9lICRAn6FTYM6/Ul83r7Lfr+\
        Cdjx4gNFAlz0gPFy0nH//flbAc33DgUt/UHq4vgHAVj93gO19Z0IjAGWAWgBOgbu/tUAFhKx+wULUPduBQ/6Qvhp/Ofauehc6DkBEgW1D6wIbg\
        5IEsUTYAr7/+/8p/9TCnsKnAGd/FsN+gZ4DpMS2hCrDRoW/gFr0LHlM+zd5ksS3wzD7YcIJwHbHlUBZBRQ5dDl3xai+2MLgPvs+PIT2Rfe/XX+\
        NPdcBp/9ewRXAgfqeBACBKX3aucNDd/8QBWD8JoL7Acq96gCoRfzCh8Lo/ptC437iMsU8zPuLiDNCAUUq9hj5nPQogdoIH/wmg0o5ePti/RX6K\
        /tLPxF/PXsWPtd84YQoNj+ucz22t+HDtIRtNKR/fsKZ+4PGn73NeQ0AjDoBiGs4FjbFiTc2TngRM8nDw0tlw/OG5/XsRzWHHz62c3p2zUHHAmx\
        Bwnm5ucUD2oQ1/K4/ekDuwoSAzkwjAC514/pXxM9ArUDMNX66avqT92V+OcEagzEBz4Ecv0PHx8LwOKA6aIMPshB4CnuFduQHFgD9JLpQ5PD7v\
        tfBBjwTOdupE8R08CuCucxF7tsPecSmwtX7rjZMgLiD/z8hu8B7zcNTQBiGAsQ/Pc5664RMMj8Ad74OOEVCi4dTeG4r70Qxwu/BDAbugLFDoT3\
        rdfe+Hb+WArJ6p3uSfU/8Xv8evwm+hryfQSv/3IDaPyEBZITLgFg/7r9uQNpBiT9Vu3cAN/0dvuR+gYHwv4JDpUKuRRlCCr0TAeS7xr11frz9N\
        fqMPo2EHYJrve2yqEADvBeApnwPQMd9jnw8gQLAScX0gyX/qkLY/xJCnkAjgkJFbL+Hvqk9ysDdf4A/tnbmCSMDozrk/WK4cD7GwtZ6h3x//mw\
        CEn3+/x99/X1MgHy+6XuneY+10zjx/O7DOn4yQ5w6zH4ZgeX7Hn1CgED9yf6pOJa6PrYDej49YDgLho96HUCFQII/xQXaRJ4+iIQQ+Ze8Dbzie\
        RdDV/5ovET/vv1DQO3Cyj1LvXmAt72NB2+5lwJPuV0Bwj2xAqCBqjlmgHUGHLfNPd9JHn8NwRJ8gwZ8v3LBcX4wAWu+7j8hwPa9GsET+i/6onn\
        ve2Z/IX0jwmrCmIewQQt8DYQ2AG47KID8vRtCNj7Wffv8CkRpfUNAcr9wgyq8AwDbgwrBfYMoAC9BkD+vR0dJYoDOw35BQYN1vmO7jkFqusv9l\
        YAowikCz0GLvI99i/9lPn7BsDja/uF4MfrJARp+on9JPcsAYgP0wl1BJz99ete20QR5fee9CsEae5Q/ewUaviQ8Zb84tWlEMECduyrG7PmwxB9\
        /14JDgyuBLwK1MELKT/+gsgb+/b7qvt+7mb0yvI0JAj7nfni/oHyB/Q5KbfumPmfC9sHmefR7eIQyQBpBsEdDvWzAlD5jPUvByzunu7iHMX0Te\
        Q6BY7+AvW51kcI9QIx8TP0bwRLDyLneRSE+fcK8/+g/MoHHgNqEZ8LTPh9FgkSCfAMCUEV/go2GUIJb+91/LwMaA1qEeX3FfTC8PgGtwK8EPDh\
        uget+LnuzuWv0DIA4/tGAFHjRgPK9df5M/xCDd8V4CIk6g8FyQfM9vf5owupFxD39faUEFIChwBdDD//ZQ0i/SPiieez0PELthGcCMoITPluCd\
        r0HQOt4AL44gJpDsELDgwY98b80RD9CokHnxGk9uoJcAmb0y/7XQso48oU8uh/1dMKYfNaAMPuYhK15xTuPwFYBabw6/q+2Qsc2P7l3onlQOmY\
        +/D7Ovlp5wXwmQGtBGTwWgqDDjQFJBQ1820ab+Sp/vn2HRxfEL0Uo/aM8vfyv+kW9BQRO93l+KUoY9K8+NrNywQ1GhYIWNoJ9PrLrzCI6OnahS\
        wi+2ANP/dpBzkSlunh5XnrJxI7BL73N+sjA6UTf7o6BrITye/56DTcxxbl2qb+tw3DzPPgcwxv6IEWXAoQFsPn1CMjBR3kkdwHy5opguLV8jAG\
        jQc08LT9HAR1++z88v0F8nzh2dK3yEoVTAMjBCcEdfuS9YQGvfrx6CYMRcfG8VkekO2oCa8dWuqy7ukPQuy936b3l+P5FYMhitQUTFj6xQGEBa\
        cN8NFPzOQSJcd1A6VAD9stTgz/gRRh8RHlXgTc3X/j/gwLKmoR/yH7BXoVG9HV8JUjcAgo+/74VRJrFALxq9yIyc/ixynBJLEYkSnjANfoIwwy\
        6e7/Hx1DH/Xs5CaDGhL8Ff4fC+8bdvezERkVPwcCGzjvnu3K6RIbpA+N3zYEeQsyEZrzvvk/3uECRRzb6Xf99hIV55ADCREuEhnLLuSBAAsQ8Q\
        dTEEElKP+nE/ECMB2pCgMOyiDVG9AVOgv2/GkBwPfc7mf/KfQW/RDb5/Gz/5j5AP7C8l4MffW9+Mj9+dLS1yb4RwjFO3PxiuwWBorbHu6A6CP2\
        lvCKFI+yHO/cAkoA/eh/ER3LP+AWz7LrLOy/AogavSn9Nz8OofuDFrUGnS3YHOYATSCDDtkrhieGM2APOP9K6eEw7fdjCH/mDPohDg0biSifJ5\
        X4/ucMLWHsvPnFyk8F1QVZ/dv2f+Y9DZHoXTAe8o8WVRdm6Yr7hAAr9j/4hPEO3PgO8wvdBN722AoOAwAGRfvk98D9AAr19QQH9AVL+KQDreWx\
        /XELbgMpCJ7+zgnkDsUPmvsQ/zL+D/lnAfP7vQ0V9LkIgQ0dC/8A4vjT8h7tueoM1Fr9ZAGnAt7tifqo+Pr7Ywb3AkYRKAPN5y78mgMcA0f0gg\
        OTBBv31/at9jr1Nw3PBPMFrg3YArzuy/p72zsZrhygFLAG6PZADzgSnRWy7UwMQAEcGgcP/xMTA8gRlQsXHg4j2xOLCJL06fk41rzzXgYy5KAO\
        XP8R69cS5AkGFXrlyvnV78X2mREn94Pg9Ok53AcSSiSo6L3l3PMXBs8ArAzd9Cr6OhWXGOYLiv/xGOIAFBcz6vAMhRCw9AzxugZVFaP7sfQZEm\
        cCNPQ/5ffv685q7S7ftfnKI1cIHwytCn35IwIbADILsu1y92z8XPuSKXoJxtv74yvyu/+6FaAKWeij9fj+9hI2D6IEjer63G7TZQAIGZrvNROC\
        C7H3re2W7/D5H/mGDsL3UQ5+4/UDzf6M+EgFTRP4/rsKhgE47cHmnALVDqICdgzNDVj58/j8Cgz7ywMeCv3oI+ZeybH9c/yP9zTWK/kjGB4B0v\
        Gx673qGtkfDY7cqb+OtifdS/3fLdAcowG9E3XqA/gkzhb19wwp/A4XbfXLAyH2HdZuGYPcyBkb9OgFUQwEA/gMJgsSBusCqPoo5i7tpe84B8b1\
        lQM/4yH1ARsQGHYEGgsj/or6EgNM5Q8Ns/72A/AJIxpOB5gDbPf3+/bxd/5pBSP7LfrU8RfzE+9t/lwDmAAL+rH/UP4L8XMAz/7z9JHuB/wzA1\
        f+dPl3+rP1UfyT+mUFv/5N7k4DIQNt8IrxQPmN+fT28v+/+OLzM/lk9i4GcfZsBk32ZQKFA1Dx/fCvB3zxUPLM9Ynvz/1b/JzxfgbN/Wf9MgC4\
        AIIFgAoDCgcGlgWt9RHyq/wf8Ub12vgi/vz69/GZ87kF9PY6/NX/L/o28sD9ZgZS7nX46P31+c/0YwKl6B39zQT7/7DxU/+H8+n39u4R8lP+RR\
        Pd884CwQN580P81fYh+VXrRvASA4f6DAp59QbvBv4J+bb8A/oG84EDngBW8uPoV/Ig7h3ySPpK854AkAFFBVUEafXqBVkAwPXg/8v6nguNFKn0\
        FO9t233wXAswC4EUOeXS6avh4PM9FqwACwwo/NTgpvw/5HThDup1wSrXJumoBTkKfsX5wNrkFOsTBHbokenk1wUO2QJDAOTqgN8y25kDICof/X\
        sXV/cmDJT2XPVbBmsOgCbc/r/2hBbUCysTtuui+hMQ1AEe/o3hRN6W6sMCUPRd9K0Mjg0M/x4wjQ7z6KwC/P97GbXtvPDYEUbyZurM9fsNNxry\
        C47rDPyWCyfs9ukS/2/soMqYyl3xn8DCB9jxX9YcCFroSf3SCi8J++3lzmAPM9MIDk4nmeeZIEr8hBO+7qwcfPCA/DXmVfrM5fD0zQlT3LUJVv\
        oB+sD7M/V/26L7Ef7UArn+muDO6+T7fgqABUn/vgkw7dcVQ/ir81o0H/s1+Lbnz+0jAOAGLvJYB4nNSv2IACUU9P62/hflmuoKEbHlfPy0CUT9\
        puzTDv3sw//YBXHqgO/9CkD6VwMF7Ubw0/t0+Eb0nQFNEMbNm+csLoYBev6JA0Um4/Au7x46zvSA/2Dj17zxCer+FvP0F6373QiK83X1pAT6Eh\
        36JQqwC2D29waR+yv6ugq6pejhSPDM4Mb7TAEU9OgDCAfE+3XezPyV7avmkg01An0IAhB79YT2mhNnIKHtD84c4CJJLOwAqLTFJMCoKPDy5dis\
        Ds0ENdGR92tCzK7RilDX1t/7FD4BUwd+9BQmgvhF/vswDB1s8bbwB+6W7UHrDACB/N0RUtFq5Qf/4PtF9UfnCPnZ7UwRYewH3YvlyhMi/x3/Be\
        0k9KYNaO8cBUnsqv3hHhsTX/dw9GHv7QD/88X3j/GLC8v1cPp+3P4EsA0rASQE4fztDWzq6urEAXP+rfpUANj4Q+se/jkA8+/0JPP4fQx//Ori\
        Vetg9e38yRna4bkGbA4x/fwP1Qsx/t/2WPbQ6k8IY/8c/HD2w/ltDgIBaQOsCHL+jfSe868EGeBuLV3Vxtcy1Q0FtvV1+aDinewIEP3soPgpBw\
        kABffpE7L3jeg58E30cvYiHQ0UqAKOCoTpvQaUvsYT6gsi93vqiQKf6pL5pt9zH/bIyuH99w/eMDYh6o7ucup+7h7pvBWk5y/04g0p8z3uvwlg\
        B6HxzAd9GWj9DRuV4pMHwPny/bv6qAlo12rxm//f+wEB+9yBC2wDexxxCTLsvwJ+AK8KuNMm9DvbZ/ZNBeX5SO11664LEfrCHHbqGefO3MTux8\
        9+/7/RIgmy4xQD3wP39zv3TwDRAHf9R9d67LID1Pdj9lrP6v0AFR0aNfKXu9cN/eQZFT/AQByBB1fOJ+YGBGEd/R4v1IL3zPEV/tcDcRI2Hprv\
        Kf6x9UUG0gH8Ad/oehWwBR4TaAu66mz9fwD+BLHyxu9z7bT6HtzE8Kvxt+YkCiHo5/m9+Injp/nQ2TLUsPJ34nfekjXrFCDQeO4p/s9JzhFy3I\
        oPzSpI/uz9aSYpCNTa9+EGH5b9Jepqyfkyadt3JZrjNvipBO/mnNpP9+H01PGxLAjHtd7sAyfToS9z7YAObLDfKd/HGi6LJUfyJeEL+BL4BQTX\
        3OXvLwOe/QH4awZdDQvx9wuEF0sXwvve9tf9Gg8SFtQDEgE4AejxZ+5/CeQCKwECBYP5bPVUDk8bKwWIAAL3iQPb9uzpigWdFa/h8f7jFFUFTA\
        B60cYNIOsNCerP5goX+HXkbvf2FasixwyqAN0GeRCN9qDzdxMRHp0NKQvTC2wOvgoxCMsJ8ggI/Rnl697O00EL7gDhBLDzHPIPBBjo1ANv8031\
        SwKhFHjtUfd078r5q/L7/pHrTBdHERgEBCEkz6vk6v4w5iAhue7l4HX20gM8ANXsWyhj3FX99+2iDUb9tPAB7uIIrPjf9XQAIPdO4uQEEf//9m\
        Pwgv/lBCvpxP1fEyr3IBwm+EIbt/o8DFrqXROj/M8U3AGyBl3tggOy6x3+9wYh+UwF4fiWAnnyFgZd9uv/4wc6DKLxtf1s+awInwvSJD/vQBVI\
        +/n7j/9QAMb6W/vRCvECMg4zEuYDkg5xBjz0W/0E+hPvnu/+9TQSfRBVBRn7vekH8w738gX4ALf+Nv5qArsLdwIcD5UJQgTxCRQHNv/GCfT9sw\
        Km+fkKU/iuBcz/+wwCAxbweAmF+dwFDQTCA0QCrvo4+hz1qAjIARYLSQLS607shhcHAIL1m/84CYrw9/wk6n0DzPsy/zvuWvJY3DEWt+4TDfDh\
        P/8l7STkC/I590T1o9xN/ufvUSX07D39IPMC96nzrwHP/eATYATx5jj+mwq+53L+IAr1/1sAbw1X9l0NW+oZ/If3WgxzB3gKHvM2/7L9/wz5D/\
        /l4wQpAeT3h/t5FED74fet9xL/Cfnt7ovuL/kT+kn0eeyw9yP8eevSA3vtYPZDCmP9SP4aAlgG9PyoBPD1L/6e9uDvN/ntA4QBsBCXBhIJkfGU\
        /4P+mfPyDcr/Tg0BDT76RQHO+xYF8fwu6r/vi/rUAM3ucfS3A6QGdQXC9+sJyQMyBboK1wpb81cFtfojCvUCnwhE+w36qANBCGcDAwKl80TwRv\
        IbBH/rK/G1/p35rQboFd0m3PjrEysCjBnH8Qf64QSR8N4Li+BH/R73LP3f/ur9SwLE7fP2U/SM/Drun/Wa8g0AmgvG9hr0gwPrBm7z9/qb6lDi\
        UAvOBe8Jcu1kHkoBQASO8qUBT+ySAXXpXQBS9YXwTPVH+fsDUvbg8Qr0tPYb778ECvX88K0C3gfx/AcHTwXUBKn33Pcp/vX8l/EqAWf4ywWB/k\
        QCbAfI+833Iv+h/af8/QFZBJT2lQezBa3xw//K99v/IASn8lX6AvNZ8fkEePxj8jz+Jvn+CpoBPvL773Twjf7lAdzyWQOkBdX9WwQn9Ov1bfUL\
        /4zyNfua7m/5/wI58rLyBQIq71EAY/mg8gv7vvKH/6j6eQXL+1z9TAZA/PP0cwdR9WUElvgY/jfgGPgt7iz+l+ZS9drzjuYuABn9bAKT8I8EMP\
        cd/Oz3XPfq/dTxafrp8fUHPQUa8JvyUwja8xkA2QhNCxQJGwW/92n2vPic/kb/RPE++kQATgbW/8MEDPcZBG35LPPDDZ4O3QpzIc73BfAo+M3+\
        Ags7/74anvo05cDuVfJK/24J1gaY0gPyQ//nENviwMYpp+DqRf5DA3kHuvmfy7bk/ALg+Ub4qfW17trx2P0E/8IF5Pe01XXpHg4WEKbl+ANrAb\
        sggBWD/UfSuO4lB1vy3L2M4HzrLiZ2Nf7rUQXH/FEKm/71+S3/6vRl97EGgQE19jcZJyYTBPMfzAntB9P+cwj9A3MFF/4u6I0C5wu7/Lof4Qa1\
        8uEHxgadG6oMf/Nx2zAOFBuj1kUE1Ocj+mLgD/DwHGLkDTIVvPsYCEM0CIUAMsYZ8SMHie79B0PIh/CJEaUpBBq2DPLwi+z296gb9/1uDr79LQ\
        ZP8eEZsezv4C307f4V6VUBYhcyEKzklgOE/7YIm/6k9skDEN224VcEKe6b/3sZaOSl5gL3i/GTJED8JQAt+KDnRfsS66jkxu+58qX3yOyiAYkR\
        Oun77zgJvPbZBykEE/foAy8Pw/eG+2IFovK2+RTpUAax+lL5Bgl89Ab0zA5I6NAFTvV08MPp8A1CHNbqRfN33jUF1wOr/g8HafkBACPytPVfBX\
        AIDgWkDKESpe9Q6fn58BrY7E4Gdfi46pkC8fIm+wwZygI0/zcYwv//ErMATOPI8pwPCPUV/On5L8zN6ZD1E66HB+XolwG/Eb72mfIpy3MSk8M2\
        4KQyK9aTJI330BCk+Rv4pAZbB9YCcAMU9VgBzvgcEmwR/O8O+LYXY/Jg9yzrOxRSD+jpkOmW3noLqfGCB6EFu/V/B2D/8AULOFgWaeEWut8Kxw\
        jH7REkdPsS1e37fA9Q9zEOvNECFwbxiwVsEKjvkBcV7kYQPxW7A3oljPb32pIEA+Vm+7UC8fj38+EP3f3U1dr01+Kf3GXymC0cAYQCSxTI+x38\
        Gg8GCggpYxJwOwkGNy31I28AoQhNKRgSUtrG2j73ygHA1KMOFfkLBmr4GACn+ojwQAD5+NEk1Ox6D80LYeyi4FDu6iG4A8ohtvkx3vgHyhSCEE\
        UDgRB5FrcPU/737XsJvQYvCFwTmh2ESwkYhihEAe/ejgkd6SUDzQ0S8ZxB+xtLQq72uBYCI070FAAu6TgHl/aFSEoZAhfoFD/8N8T1JaUj5iGn\
        FTT1aRJKAEztGf3wE5n4cv3/E6gQ6wzw/Ejyn/8KBfX33wIe8mb2V/suCf37nPqy9dzxgAh28VcKlQge9lUC9OBq6sPks/9q72b4vPbwB9L7bP\
        60AhT7hvy+BBMD1fvBDIHzWv/D+XAEKPKc8fP56gWQ+7oE6P+09v/02vEyAKP79/H/9r4BEflU9+EH8vQ971IEhgFaBKAIpwsl/CsKhP0Q9+4E\
        9/yj8pfxN/dD7TD9l/yz9gP/p/RhAMX4TPYJBdP+CutF9Tr+0/ce9XX8Nfke+QD8Uvc/+Iz46emb8ubot+/D/PoC3e7p/NT9PfkCABwLW/GLBK\
        rxB/y1BCL4YPCFBETuBvW8+RUBVPy5/xb8ngHP9L8Ky/mmArECxfhcB2zuE+8L+CPzsPC//mD8pOo5+XvoqPxo58kZaCwrRlgt9wo44fb4O+PR\
        7wnwVgdY/zYAPwtI+WMRTvCwF2cR/QZqF7QN+w2ZKav9lt9w5XcM4AZb7hcJ+uEPCqATHyS7EunzjwOx9QD2HPts/EcaA+Ua6qn5DAvKAlHlad\
        cS9rP2h+hiDJ4R8Q8yG/4hOxJGCYQHMhDjCjMGHPVr9Gr4lwtB9hQC7QK/AwIFGicFHoMjRBAV8xzwu/hi68LcIv8zFdQNqvpx5wbudgwcDwXs\
        P+sM6w8U1BN5FLgYeQHy0U3u+QhB/q8LOfevzTjyiMXFwpjxs/EE64TI1gUS/9wNCSGNKQcdXBT1C0vwlPKF+fn76usTBcfx9f3h/oQGlwOvFw\
        v8H+jp8YXujBq87o7/NM5TBdwARxGb72FCTwUbEkX7vgPSC+vxnur0CCcCU/dTAQYVEfqwBU775Ac998MijxnGDIwR5fwsIAT5zep6/mn11fJW\
        B+MKeAKABacYegTbAP0TDw3mCRsTyhNzBHLvgeRi6tn8lQN2GRffMu248fbYFOCc8kD8xPD57C36+wtC/9D5VQ1PCP8HEfft90f/FwRVDHAMHA\
        YN+SgBDSqGH9UbfSQEA7HtmBSz/y75wu2MAy/9DgkgDQYXAw4++pMKDvmS/HoRbQOTDv8m2QYj2Mfsp+UG+dLjneFM5Jr6fOM0CcgF3P+q8OXd\
        7u/n+Mfp5urN9Mn9qAqh/1sOePYoztnnMu/FHDrX5wGy73f0bvcNCbQCMPJQ7hcBFgBR2eELkuv89I/68hK8HfEJxwbz3Sc9AfzQzb8LRRWS5v\
        E5uxlYHSgcDu059x8EA/XoFbgf/aAMxSoo4OaJDEjbjhERLP4/LWiPEIT9/3+XhGf+XxYyx80QRPyGHEMI4SYQQtB8N2mt73g4C/zfaOgb/O0M\
        oEmoeFarOXXCKadq6W0HKcqEzsr9r2g1QqwpQT7lZxlu+tcJ72MOFqngqyv5lwHGPeDVI1mpA8FUQ2aWCMRlLTxPTSY1PQX6TshUeVeW+f/L3P\
        lr1txQ2B3eBG7DbiU1Yo7cK5sxtuskOuUp3BjE3ri9/B/7LDuFIHYAMQ3RDL1ffA+NO5IUMza70J4XnsQbmkobpvnYoDvaZCbCUXxFlz8legbi\
        M5c348ru+8uT/sCSVxa+HNVflRA+WyPlNRbU/n0NstE5nm7L9uKsDBkjUA2APmPkxL5NyDvzrgESI9Oh+q1LJko1GewD+VqTodvh9w3aQQW2b+\
        1LOs9EuAUhRyPK1ucLtgTMoC7GhvRfJLhrn4OUtD8e/MMBgJgSBh9Ck6A8GCaNULu9JEwmmAGA/gFKAvG1wvm1cjO2y/Wo6vrwkfBLHpUBwN14\
        M/FC2wE5C60JViTZ/+bBBOlkFpH2dPxj+lcJRP8Q/6j9svm/+P/9kPCO/9gHY/+y8r8LpxRbFZUQwASCDcoJeg2T7nEXKww491n8zfrHAC4YT+\
        yY82cPyvF7M6f7OiSwDQ39u/M1+m8X+QPo+ykEKgmQAMH4St89LDftAf4j+DUKYhy+D/MUB+7h+ZIBkfD1GNcVMeUy+iI2wNiZ8/cxq+fmEiMk\
        yejx80AFls0i4RoOre88FSj76eN2ClPsCv9cHNj+C/u0Ahr6Ta5x+9oinvM3PCbPZgvAvT9bpBVS37kLywiR8vbss/NAC7UZvgOy7ov8RvUCIu\
        /1cfOCFMoEegKU/9T2uBiNIzISXwPN+S3g1RSy9l0IPP5j2wYTEA359Rz2hhtJCOD4YgSz+z3XnxUZ+Wz0xQ1aC4r9yOVhAgnbjxKKCQf5Qg35\
        zeENeerC85HTXBDs5bXnN+z/f+rw8BIPAL7lxhZV+xIFNhW08/r4LSE5Bk75JuzV58rutBcWCxf44wxKC+Ia2c61D/PfhPfH3AYXG/bxEW8kew\
        YXKiUfu9iTAagKz+3EDpDVAyPvDTofBPgG+Zbr5QkmEpgC6QWvCcYNmRqvAhOwvAfj3V8Nvvf9+TAVWPSo7YjxofQDDxkPafx5FFAQ7v4x94gU\
        oQOWHSX/+e0bFt4B3QYE+DnuZhRuDiAICw+9+0v0avmlBAAfuwBh43AH7QS6C/naOP/r9wblEx0D7GsEfAWpEQkEvezrAR8HJdno/FEQvvSgA9\
        TvNAhP0vvwkPuw+QMLTuMGJpPz0AvgNirZLuTg9bznWwTR+JfrTR3g9lbsIw4/59LmTABeEb/xUQm7B1wRwgy+/mjv2gbcA3bhNvYKIRULUAMg\
        51D3+wYU+Pv8sewK+nP5jf9x/Cz3pe9nAe4RggyDAiwXgBYD/6oLfP7dCxUVwuSGAjkXwfz2/GgSbv6c8U75Dv5wAwDVBhrGBB793vn0CtYL7w\
        xzC3727vU284EBHQPRFjwIjftR6Dv2FPan6IkHQvNz8y/3Pt5b9m30Zv6NBnf6bTUvFeHz4NUHGM6+0x/nC+oENQ6+GasEXvJSIbsB1htO/vER\
        Ed02+IsBs/03AxcWcv2C3GQBifWbFFsgX1c7300EpTslrV748xkj24caFv5B9isPkP6T5WjpmgDm2/jx3gjk6Z4UhdnS+XYeC+wHDe/sBPn7iy\
        z+bAc+B082Z/i8Dd5HMrGH9FgKGAoM/pEEF/fMAZ4F29I429UISQ7OCrb+wetz8PHVi/ohDYLrQwrXEJv/CLO1+QcMoeZ8BIPqtNyC/BP+Pg4h\
        32wiRf+V+E8fBgQsBzwUTxDp68MZ/vI+HK7/9/4FAZb+dgO3//EKR9u7FLjw6f1lHh3oA+7GCZIhWxvk+pvtbu/Rsx8dNhJ6B7gBzgCJB88E1A\
        vP8DoEPBXnHnDODvDV+GP4UuZbF/sQKOg6BHz7iQISGgX+BAxU/7D6Q/1lPgvmRAXIAhH5hQ5pAFwBgxd4HpoZe0RzA+YG6v/bxisOSyaL9JUR\
        t/d9unUgZOhH8ws6PS4sAKLYbiHpy3BONRDvDtv9UwhuFuLwUd3QE1AD++la/Ov7bBjfIzAP5fy1DJj4Ia8//LoC7hF1IunpvAkP8NTzihKYGK\
        zCtBbM8gdVKx0KEQoE3iJG0MTpEiNpBbe55+VNwSQNmva0BdbmETBgGY9AV90tD/fDrAeNpeELPzGUNv8JWuwi+Er2/fnfJOHzHhRjDDkNfgnL\
        A4z50AwwCT4OYfxKGXUAQPT58eT3uAS68zL2nQV7+Kr2bva87yYdWf4BD9H6FDYuIZUGyuirOAy/rh0VJZCyCPn0DW73kNXsKGEG1RUMEydNmc\
        VVDpow9wys4K/8C/8Z+bkVQwKzDUcPpPs/71EaKSnu727jhDKCth0uY0FupDX8BhQHD6jCsh7z6YIl/unsV5m7qtHcEsP/LNkmHGkxX+LLAjYV\
        CQyyEEMDYQj21Nv8cOSx+UPbcQbs743cIAv96E/upesB4/71y/vC9CEXVgyZ/aHn2PVWA3/7awXXyioQDOh87tXqI9TdCQ/u5+2pB4wBuBGZ9K\
        EWwfM9/sYTDALo/NryvhsbAM/w9hBY+mLxIBEP+NIRagqC8s4EdueUBlj3QwOu9k0EzQAeBIHZchf8Hsj08Da/F7YPBiPv5VwFbAk18Wvm5ffY\
        684bnxZ15qwImfPY8wr8AOvg7rMZWgU37pMNFw5LA4neNxRm/ID0mwJvK7wAAeEGE04eZfCGDKAPIii78LP8e/Fz/c4JCDXM4lYBc/zoBvzj0f\
        7L0tfvWvVqC3s6nSj7LibcO0SA0yNkjgtxCPH5RA/kC97uiem4D0s6pQFC/EHthhy+L5QDyQi/FzsKrd6w63D96/fWGa8ZswZL7cUBKOEJ9OL1\
        hxEhBO8lCjLYBlfxzTGgAykDAxe6RRESft0V8KTxjP+q06sFJf49EfvtW/W5EfQQM/SXMg3/qBY/JuEFjuzU5+D44RDRtiDOOvMH/zD/8wKOw6\
        AbM+bi4nHjkMrZHHvsgwnkAPnvfjQKDefmPgBENAv+ZiVKFOjRk/+8HBjmHv+YCKwE2/Oj8RAARvdgDr35twtdESwDdQ9U+JkF3Ra7CCkLl+0f\
        EkL8cAauAmH3cQNaGIMDohWPFgQXhQ3Z6dDqhPhS7sMbouIEAoLy3PDb/7fqLPPfBokQxvBg9eAKDgJ8/9X1igj59p4VBewM8HzhYxUN6U35gR\
        4s+nPclAzWEpP8xQfc40ExxPaXGhzdL+Rh+D/dgviU6ms4P+Tq8zrQTKxtDwGARIryIGnqR9Vjnam73vY00834rDK+xkoomyJmFGosg/1PxWTa\
        GN4bGjY3e1fCDHUZmygY2vbE1Of3KUZZDg8I+3fRGirg1Kcprsftz8j+lkhq1En29fsgE1ZxVvql6jwdRRiOznIxKT+K41UgyOBgD/pqZjqSL8\
        RGjet0/CP68CwGyCAsTBs46KzWFAN+L1k8Mx3cQKMpALEnq/0HYraZAyTK7LhO5I6wZgslCnUPbRds8MysMVcmJ07rLARk5gH23/jtyQyTotth\
        0iinYes8DVvHNMRG3tLrPUYWVQAa0dedwDfpo/yIGpwm3M3mpEDOMDqP/+fkfx4NRXA8ziJ/zmjKWvkL8HAOsdyFFrHZBf1UIP3x9QDQDRvgFS\
        X6MhcGLNe81t3rtxlm7kAOyeW7tVDoXwJGdTUV/kb/f5JB1xWIQVwviNHeAEjDuDq98Pwn0c5ay52hm2uupvQI/39C9Z/vzhgwzR6EnfIUFGWR\
        gnYPH+JA7c2ZNIn+vN4gGmMLJiT7IxurklZX/mf/ei6h2HcPWt75AfL73PCjBFwLVggXDCz3og7e9pP0MgNF/kYA/hO3/WD67f7ZE+AC6AvcCu\
        AOqxD7DOjw+QJ4DlPykBVT/7EFVOSx6Yn++hvjDfr/Jg4gDAGA2/yQAjAjZLz5ISjiFyO/Cvn9DuF4+7b/KgpXEEfvj/tnEg70vOXB8kACjCPk\
        3uDmdwYlLRkqGgIN+ofWmPgR7bsGa/gt99nzfesHBAv4DwswD6X+fQuJIFjwGONWyYIOfAd38tf3/o3hCpgUf/Z38YANsNEz+KILbu5BA3UAWu\
        t0/A//Sgpa9kMcMQ3ADlcI6grpBvTgxgHXEPYQJSvL+0gStPWMCEEHHiXyTRcJWgWFBbL0hdn6EZz+g9jqBB8G1w5BF9oEg9Gx5oT5JQPBALcM\
        g9SKB7kx7Akc6rA13wqk6Vz34rTxvDz8Ju1fBxz/4BRl1JgCnv1fbn7v3uzrxaLndxKAE/kEcTH0B4UKASDk2DsExzbr8MPztBHT6OwIwuu887\
        flKRI36T7vjg5UESfkQv6q+i35ugoZEVD3jeNV9ccE5fVe2XMYtgvlEloEeBwL/ejj0gcTCwP5UOoI/srwCAD+ApELaOcU70UQ/PpGD80YOgNg\
        CGgKAf+JB8L2QABg867+HOP88V/Z6COi86AE9ufp/EIQz/+u5+Ljtgz//DgJOw9o9aEkVgVIAg74//Ix/LsF2BZCD44INA1ADykLW/zz+r3/9R\
        tkHN3lOB1I/VAOuf91Ow77nPOkK4kI6ey85AEMyvz0Cls9Sxq6CQUJcu446+b9CP8GC375rwxMDLv03fz+GpgFpCQJ5Pv0+PsbD8MMkficESn2\
        w/Lp/LTzcwFI9HT9d9Xl+wb6Ig/i5WcY2PjB6zoD1gvo+Rv6KhRVH7Ts5PBP8j318BNKAFcGMPhJG7IqJf4v7/r8exFP4z/xovrWBGrsmfb2BV\
        MMfxJ3+Yb+kv0DFSgETQ/g9778hPr890sUwgK3EtXmKPpX9UQBqgyv69r8o+/7Cb8EpwOdE9jmc//H8lMEwQRM71IVH9ac+KkOqSik/40DpAtZ\
        7XQBgQeF/HESDxm0+WHsYwUJFN4I0gNQ/RgD5i0I68kXpPlr9OEJPQlqDM4K5+/xATs2NurdBTMAWhn/Ce/0wxsPBWjrs/D+tA/wKQBZ+RwNfA\
        AwEK0Jzg1UAjTlHf556I34yPb9/M7xXACvCMUpKO77GyS/QPrpBu79NwOp7qPwVARAEt3BCO1z4T0XRPo+LL7nZwFBMDESXQri+nX8u/ao/5z0\
        3RsG5xXTDR7c60EHRNO49uwTB+Rr98QK6CIb+bH/9w6/A2sNByct40YBR/Y9ChX5HQkP9oHwK/2AAasPcfRZCkMA9xv9z17+0g0E464Qqvvu6y\
        DnrPfmz2fOahOXGGbzcvcj/HMLycYX+Zv7BwBOB6z8QDbHD5MGygjI4ePuYg/y54Ti7At5Dg4JuvyBAnr4og+z2An/DwLw/PXuxQEB+IMGxAB8\
        GEsm0wZHAh4e/+M6+6jwpuf+4JwGAQEKEAr9a/5WLD/UHgiUEVAHcS5o+V4J9BkMGWYBKv/E/Y0L4Qza5Yzb4tG0Jyn7MyGo5Tn28vXLF5vrQN\
        flC8cM+hDx614FpA046KwN8RTCFxoO9QQM+l5LmgII9m8akvYX+SMETAd45cEOF+Z3FZrdzvfMOnPyBhA0HsjrxRJk8qvttu9UGQTKEKre/eEA\
        ke4Q/Tz1WPAzy8ECW/C7Az/uGQJq7HELagWcEk7zSBYHCZoEx+QfC2j8Jfbu9cfz1e+o+z4Bdf1QDT7YiQFk9lMddvOJAbkNkBqh/mr5LADM+f\
        AM2/6G88MZWCLKCuUDKgXeAsciDxySEkH+qy0J7i4Rje1yC4YGdt6jAYv9b/uG+9DPc/q2DmjwoQb2C1oYPOhKBnX7k+sFJdgkpRobIuju6yUs\
        x5Ileetp/z4ri/Nz/W4HcD6FAKYpaTadHTf5fxsd7bf0cubLPXkHXvMz9Y/zrvZUBsXjmPu+Gvrwnw1k/OkIySEc+Q7wYA68Mmn/LQK1AAz0aA\
        zLrXwWMgek+KD/VvV4AuMGqBVv9XQJHP7q+ScOhfQN7oMVCw+o8wP+hwR8ClP2/v3bGGEIYx+5/QHu6fcS/sT38O4MLYUSL+MZD3sYkShR5Sr2\
        t/JeAzAbJR3S8if7QwLz8Rr+iAgm+vcKrQb+AoUU2RqHA/P9Rg618XsKfglE5YTqKQ21BwXwkQciy1P+Uwc3+VD6pPw2/qbkBe+U/Dv9sC2jBb\
        4EA/hrAawTit7i//H65QbWDaz5RA42/OML0/21Ex0HpQEjDmz3PB3qtHEH1/qsJRP7LwOjNQ8IegpW1KXI9PKEEhvmKhYt6LzrlvnSKGjq+V80\
        +TH/9u6s5n49Or1x0Rkjevr4AoshZfHG2a71hwZ2+DkVvPc/JPPh1Qm6FHALUBFP/sTe4QG3DNjoGQek1mP4TyGK4ZIhAgoDAH4HN9Z6Kwb0Pv\
        zsBzL4WPza3ygBpP0mDoD6G/NS+rfwG/rX9Kv6wwfc+wIGo/J1/NDs/fqJJGoPhAZqDBvyxPso3+Xz7/gtJa0hTec8/U0QrS0pAWsAwASP9V4g\
        WhUt/fUO0y8kQRT8xNYZCZ4vBe1J+HUCdPhfEAv6zfqfA2QSkCDiyuTscfjH+fTkZP558RzpSP2r/JwBJ+2i+B4E4QclBJsDXASq7Wz9+gBGE9\
        UWYA2xAW4aYPhmEqb4Hvst/ZEieOMU8JcTpgS9xqTlwv++9C0ENAU1EQm+H5Z5wlktxQqxE0kxfKl5Ces0R9fU+6P3aiy2DFoQv/u1AXbWAYAf\
        JX/+j93LG5rEQ9PFAngpTrMcvWHY3iJeBcpWvWN1KVNMYyhgKNIvdypp7k0HTgFkGlW3WPz+CN4bZd4pt6UUXzTXDt4e8u6KD0A64OCZ3Z4Pjx\
        QaQ562+Q9S9enNlvltI/ILK7FPPYIu5haA3+M45WIz/1014Vuy2Hr2JuhJ6BzWQ0omwAXw/quUxYRPrCj5wBNJr1A9+O/VT68LFErKS9Aww+bs\
        Hr4f0/cKP6fe9L8Zbl6mRNFVuzrIP3vztsa+yFoxlgSUyBWlya3fxnVD9SoEMXoiFNp7q3/Z6AEyOzUZMWUXBtD6C1cF+5Hi47T9BiH0qtenEj\
        sMsdcG7fMQpzAyA1vQymMqaXQSRUcbqyDWXSVUmkyDEQoBgE61mDD7N/zOwjGJ66/06c8PPW32ubij10fJEBZaGzPXVL57077hW9E8BNw9cjoC\
        tmyqtF4ZVNWsgNrIQAdAiLtw3km9gvMo/tlBrkuQQi4y/3+e570MMdtj2/1gxuKxEGLdPD/DFkXAYMPXCcwDzOukAVgMdS+n50sEG+2A5xUEOg\
        PzChL+9v/pHc8NJxDP/1b86/i2AqHs/e1P9/70axxJDXsDXfLdBHbxAfMSISzywQxBDWv7I/5JFwf63/B0A8ALxf4+A7cIdgiw9RjlEfXvAi/i\
        E+OF/QAT+tsvC68K0wZx9ab03SGgCrfo0gtLEBfpHxpM8l75kO8yJPQTuAeO9doKoPJjD0oc6BEP6+IXoglD7H8AGwSeDnYLYS/V8lfyeQUNAf\
        3wJg5g3vYRaAAmBynvDuPBH+4TAQG2/kEodwuRGVoPx99LF9YBcukjCevb7wWSBzUcPQQ++3gBJeDwDzTrY+jNDF4FzAiG4SMnUOvXHPH4mPZo\
        8tAdzfzm70AGUvnG7zYkXhkHGB72xyr7JW366vqh5VELdht6Gxv3quRzJzAJyQpyEvYftTC7yPb6V7OzGgf6RSkO+NXymyhdPIgKEQ8gxJgjCB\
        wuG3rSzNMj+iXDsjVR+TgTRfgAKe7/peOPHXzwhBYzAOsNZR6qDYoH//beHhYE3vEvBAL4Hv3D/uPkjanFA3wTIgrBFUzrbgMR5n7vmAv45VLy\
        rAMI/fzxTgJI8ZUA1/7ZFRzYMwFYDHQYIv4lANQTOQi5EEsNQQeMEOURMyMcGGbx/v6wEmD5ffCOAWMANPOG8qL8xRLUAPHyjgamI/Hf5/kL5i\
        rsku4e2QQFnvQBAeoG7wqHCOgRtwU7+GEFiustESLw4wrb9u0MSfGkAEEYy+1v8SwOKupqCTMNAfGR//DtEz0sADMD+vNWDH7uih/8J1rpRARP\
        CQ/t4SQrN1gQluWlBukugNDT+QjiDg0dAGtDtvP82G8awgcCC48EYRBNIMqjISpfCx0pNOMN8w0T+gndAYb/+AF6DX0NoeOVDLoVHCUC+6X4MB\
        dqIuPXbyFE3+wINi2R9PMpHuM33H8LThDgF64YnBxE/DUOqBP/6b0NDfr9810cfN1IOcsI1wvYAbUZQdnnDfcV/NZzDN/sdBMk38LnF+6B9YEO\
        Z+7pBxwN48z9+HIHKg7G2U7lG+1vEMUA5/0c8LT+zPiT7dDocQhC9mAJhh9W+xwfrN2DJvDt5QLgDpD/L/ck86/kIA38D6BPi+tMAvfiPQe/Do\
        b/BhuP7zTxF/Y7u7sFv+53IA7jxCY6GDvtzg4ry9QPDRAmGpXqmb9pCkr7HwxL9t8T2QgOJ+jfKgiKDG74AfRF96YTwhIi+p319/HPCcz75P9W\
        6jAZzAaD/BQSXOyMDLzxyPPq8DwJ/RKe9F0DD/ZYDsET7M6mHjkKqAu5CanwSvJw/Ivm0QMw7LL2IPGEGK0Lou52CS8AaunjGMvlnvY5GijvAf\
        zvBYzxZ/1A+zIGt+irBXDupBH/AevC8vv2At0NoPyK+xL28uYUAu0MGAANBZQGn/9WEF/5tRIOAk7vN/o+6lraIiUJ7KEFrOgj6JIRFB5IMjD1\
        bwhj/2v/cAMxG3sB8xGAATkQDPV84pwG+RwX9jop0uZj/6cHENG3BbUN5PMU893O/g1M9cISWPro/1n6axf+5mEWO/QuEfkezARPDrQCvQRPJB\
        /+xeMxLIsYdfLoAk8a6ep/DSz6B/4aE24Rwgxm2THxEB3p7en0rgREC38JFhx09qn1ghbZBq/8APS/ADIWcxzO4wsMi0QA7VH5pvs9EZns2wHf\
        6acOGeGX/4AC+usr8wT6tv+yFswJKxXjAF/fUerx8lMKyfwX/AkC1/RT9+oETv2bBhcS+QE//7DzqPEJ9eLvzgkH9ZnrNxWg+GkegxJ3BQQRcA\
        n0FzYa7sAbFKcaPRY0+fT9oQoR+Yn4de1m7nzg69QBGOL56fD7C0YBB9ZuCFULtvFq+tb6HRJO/5XqRBQDFVnp5QlJCVTdqPNVCuxI2wJN9/z+\
        Awdj72gM8AruCygS0RZi4aYhZvWN6r7kvha9E37+GQSt2Zc4YBfHAqLtofHg68AZX/xe2J4Kq/edBIDx6Q5sBaT+//AD/eTiUfYV7dICpgh+IK\
        fzGPB9DjwO2/gV594Bcfbj9JYHzfbG8FD+CuPPHis9n8ZZ6BhqlWHCBP9/0BQtNNnultH8ATtL/52ZF8FP4fBhCKjBBMsr6xUOMfG72qQ9IQUo\
        32rkoOaNLWUl6wT08arjc/ClC0kE9QR3+bfvluzf+qsELwbTC5sF7RAn/38ATQZ1//HqgO6W9GkWbOqTAiPoWP6g8SvtPQe7EJ8P9uzayy0S6w\
        tMDhv4jPku/dD+DvEX7mvyZhWHCroFgvrZIB4OnhYzCQH3WSPJ2mgZOMsdJYIi7g4N9zHgQwAd/+9NRCmt1jD1yvgz6gc7zfw+BpPt0eMkEDU/\
        tanNMro7vQV6pj428wXFyNnnJxVrFP2z6hTh5XOuL/k/6SHllwBy8xMFM+zd+Jj/SfZ+95ofeg1c77YQKxu9D8rT7SqzGZPzYA0eDTgCtQwW+/\
        n0GQYwEGgQmvzQEVzybgug8BsP7AU+B9sHBe5vHDrlJ/Pm77gDIAgv9ALtiPzS/04amw/77N7r4wZN5mTzkwEr8ogFrt33I0j/V+qI78P/egp9\
        B2H0zw833Oiw4wBR+pbwggFv+24VjBL2DKYFIeQK/rfx9PHF1un0yRXP5CX0hBclACAbcfRDCW4HIAsY+YwOjAldHMH/AxwjBcD7KPu9BX33Gf\
        L+6j7u9PMkEjT2h/OO/0EP0fay9kceWu38/47t+w8kCKb7f+te8/4begd55in1caGNR6i4Kyu8E866mIO5KGzz+flCw2AsN83IDSbjAyFuHDIm\
        bO4BAzDgzU7P6QGAsxNgUGE4cASXFH3Ib0YB74UE+gcSD6bJ4Vh+QhvDXa/t9QEof7z6pAXgDD2KD5b8yRYV4t7EAo/K5OA3cydtRaBB4tAX39\
        YF10H6PvHX7znNv7LPIs6A8dkuLBJ3LA4oZ7UDH2LFUAYs2fnQz/h7ylGmAhqjklYTGqSJz95DQN1Gu6EmnfjqLeouUa4WIZb0sY6f7tT3uP5p\
        uCgwUtDgC9qzbi8ZBEHDdw0wAHg1wNrUpNATtb7ExK1gQ7pPMQLGJR9HKI0L3zhIC52RyzXQFVcE6YyAuE4MVVTVO8swHPXBBVvejuUrthgvpD\
        pRF/PPrRSUaJhFuVRJK6MPeMR5B8UJAYCQFoFMsP7a21sM7/xftd6a7uP58cDry994afMsmjHd+sVI6gAZ/tgV2DO5FokRkkhkKNxDrvY1Ntyp\
        mffxQ/rBVm1wxzcN+ejw/uNIDIIKXAGAxPJc4yUXhjxyhM8+u1OWB5GzZyCHOFI4PmcAwsZS2hQ2TmZJCgt9uZsu/lcYZHeA94yuDYIIO2ODBT\
        QNKu8FB3MTRxQW+jvzRPo3+yoAWv57JUEFtgcQAr/6eOw37CXx8gdsAcgCYPWm8LoAfuep+tsVVAe6HI/rdQqR9QUnavNG6aXx8/28+hXyEvuk\
        D1//1Nfj69MAShveGG777gJoAVgVbxMS7NHX8+hiFVkqMggn/4cQhxicGRn4wvZwJywIlAIE8lgS3fBu9SDz6EW8APjjBP8+A5v4xwucGFwIzg\
        /I9t4Hqv8tETH0XuwLGS4HK/oBCC/9Aw9MB3kPoBXx+ZjpWgp07C/jcPlMHHHpGAaB4dQUzvzB9wDkTwO66lj2zw2+/XEEWhoU1Z/wzPuuAObu\
        kO86/uby0xYyBeYGufusA+3hmQOq+xkJjejxLOb5AvaN8mEMzBe+HKoIb//JECEV1wJjCAcAL/psB/k5mBWg+8oHlP8GA63ycwBdBFML9f1k/B\
        fyxQI+CysJ7v1NDXkEZgqq93z9RQ5kBGT6Gg7iAeT0Qfxc/HP+HOtjAxb1ZwDy/pUKE/GhCHntVvaD9VgMJ+Mz8n0RB/jE7Yw6uv2s7Qr1YQcq\
        AnQlEASbBDoFDfbS+jfxJf0nBOIAuCbsFZIJ2BQJ/ccGVQ1B/XwBxwAwCsryAfh2/vf2b+8oHKoPHQGe5REBcA+TEGYNefsUD00VOQ869noMdg\
        Zp9s8YhhirC7UTSPa+CskJD+R0+MT0QwPpHDka0BJS7TF5ARsMAZkLoTwh+RQBEe2M34sj7/ueATAHHSM/BXYZ9yxR85/WYP4KDPYfTxe9ApDz\
        9BTD9RsC++ggAEz91Pei87FJX/iV4jD8gwr+Eh8t7hRS8HkbmP33FLfuq+/V7Ir3vDLwCSz4pwytEfQHku1U+q7n0RP+F+8Q7P4HCzkIY/8q1Q\
        LsrRyF/I4DQes+BDn8OfOa26kAIfwU/b70pwd8AzjnVgw2G/rvE/7j8XsaEuy49T33EvaE5/gEpwBR+MDs8hSf/ITzieTPC9QBgiQ6CsQDbgDL\
        /VYMPvO89scHWRQaGLkGmQXDCO/7+RgyABj4VAES8pwIAAqNBrsBo+0HS2kOYQTy/z0jUPxEFRwMTwPh/iLz8wCR/YMBXQ+rI20Vf+/d8mPzwf\
        di3EIYDQSB8Jn7hO66AM71KBCEB5AH/3+gDN7udfg1YuT4MyNp7r0AjBhCA2sNTRcPKsEMvAp7MILYE+Q29ogeCbLUGwj4p/reDEMBUxQA548F\
        avUE/xPrchyI/ZAM7Oew8qYQlf/EAcYEOhF1D5wUofbBD9rydPkELUcdjPkUFbz9cA4n8wj2Au+/CicIvvNi+zoHVh34zXLI7/xNEn0Ci/kF5y\
        UDuweoA2cHQN3G7Ine5fme45HioN8eD2PzcgQREJL1TvqH8tsG7+/U+E4g1AZMElvxAjwSFYXt8fQ5H/T8WwC+65XoXAGq7D0S1gSDGr8SHyJh\
        J8vvTtnpDe0I4/2aGlwMe+7YEPn5JgQG2n0LFwo08PD03SILAoUTigMtCOwOYiL3+3H7JR37+bIYbfPPAWIO7xutD2oM+vmM/GoGCB1E9XwPwg\
        zk+droYAWR7435mgNmHG3v9/qh+BEROfi6DS3klvkG+MD4Ywcd9BH6aA+B9p/zwfKDCSznLPGtAV/wWAeZ6bMCSg3fHMMCpt5rApcdj9oW7L0F\
        gPuYAuv2Ns2/ATgOqdre9srfhuGz3YACDtuO61LyzRhkAof9Lwg29lD/Yf8i+TL5AxROB90e+/se/H1yqwCNAYbz1Sfp/87+TviI3zYRhAUUCj\
        QGewz7EBMNRSkzBRPYHfKaAbXkfwXqC+b7iv7gBI/xvR/XBobu3AA5KhEqI+/4OWMiPBBX/GAGFQShGOAUawF+/Com4/UnHAMNHQhk6332Hvt1\
        aWgg3P1nCXzv7Prj9bMEsgfQ+NjskSz0Fk4G4vsgGl0L0ACAAyPxhQOm++4FOP64ADAOQAAPIWDn0u0rCvISyxFFDz39oGyl6m4EcZ4tBrAeUt\
        lSFXAIhP6bCvIB/Ou7FTPp+favDg0qgikX3j39av3/20cYGtca/xsQd94h/8r8U7mw9iQVtM+nFYwKGu15HJ3w4xfr5qrSvvXLHLroh/XS5BoF\
        ignENlsjm8eH63bko97KJZXYAfDfHir4OfgL+kblZfuvGAUdfg5C9vgK6t5IB3cRzuL26iYEVRc96esJ/+lzDqwD99YW9vbV3e198tAAhB0i/K\
        XZ/xK8x0LxUQE63xEAe/Wf9msE4iAuFRn6cwZ0+g4PRPMM8VEd1/5U9Evr//S/6njpsfpLAa3/JxcG/C8E/A+i8NXwlxnxDHPoQwkFEC/3lAva\
        7pAEKf1rBrgB9wjB+ZAm6wnb8tEFF+1LA3YOySTxEsEH3gNhDyfxy+XT9u8QYye+9xQCBxAKCJH+YPes6hEA+/o1D4bsBQS4E0QGjObMH1f3Vv\
        pL7tD2o/5DCsENbvcH/p4Ecv7Z60sSC/9xBL4YhRs2BcUCQPqME9r2bP418aIJxxPeDED4RfhuHbr2M9ZW51MjsftmCtrxHPWnDJILyQRJ3LP7\
        xxbc8dvqYgdA4yEQYAwXB+j+LQGD+48aUe50F4bzFvlDENUI0fR9+gvdCfMAFzbwHfim+Ff6W/6FEI4VBfdL7DUDB+kwD6YD+vUgB/4Lcgad9r\
        zhogIKDmH/Jg3CAWAR6gAE89Tr0SO7Bhr/pgC/ALcKA/xWBaHvjQHx9wcQovyuABoL9hOYF/Tx//G85nUCLwUQ+QbpyyF7EnTTvkBWGGIXtgHg\
        Ga4hp9xsG5oxRVGMIqbb5z2VGhPo3riLUUUkYSqowAGAacOJ+sEJ3A9F3ZLOWSIF4GM/fEj2DYZJpiU9Olc+NcaJG+3folbapOm9eygdr5+KVT\
        LyN7PRVqm5lC7WLqcBgDWkr7IzOy5Bpc5e7n3s/38=
        """
}
