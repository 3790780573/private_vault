import Foundation

struct VaultRecoveryKey: Equatable {
    let display: String
    let compact: String
    let secretBytes: Data
}

enum VaultRecoveryKeyCodec {
    private static let alphabet: [Character] = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let valueByCharacter: [Character: UInt8] = Dictionary(
        uniqueKeysWithValues: alphabet.enumerated().map { index, character in
            (character, UInt8(index))
        }
    )

    static func generate() throws -> VaultRecoveryKey {
        let random = try VaultRandom.bytes(15)
        var values = random.map { $0 & 0x1F }
        values.append(checksum(values))
        let compact = String(values.map { alphabet[Int($0)] })
        return VaultRecoveryKey(
            display: display(compact),
            compact: compact,
            secretBytes: Data(compact.utf8)
        )
    }

    static func parse(_ input: String) -> VaultRecoveryKey? {
        guard let compact = normalize(input) else {
            return nil
        }
        let characters = Array(compact)
        var values = [UInt8]()
        values.reserveCapacity(16)
        for character in characters {
            guard let value = valueByCharacter[character] else {
                return nil
            }
            values.append(value)
        }
        guard values.count == 16, values[15] == checksum(Array(values.prefix(15))) else {
            return nil
        }
        return VaultRecoveryKey(
            display: display(compact),
            compact: compact,
            secretBytes: Data(compact.utf8)
        )
    }

    private static func normalize(_ input: String) -> String? {
        var characters = [Character]()
        for raw in input.uppercased() {
            if raw.isWhitespace || raw == "-" {
                continue
            }
            switch raw {
            case "O": characters.append("0")
            case "I", "L": characters.append("1")
            default: characters.append(raw)
            }
        }
        let compact = String(characters)
        return compact.count == 16 ? compact : nil
    }

    private static func display(_ compact: String) -> String {
        let characters = Array(compact)
        var groups = [String]()
        var index = 0
        while index < characters.count {
            groups.append(String(characters[index..<(index + 4)]))
            index += 4
        }
        return groups.joined(separator: "-")
    }

    private static func checksum(_ values: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0x1F
        for value in values {
            crc ^= value
            for _ in 0..<5 {
                if (crc & 0x10) != 0 {
                    crc = ((crc << 1) ^ 0x05) & 0x1F
                } else {
                    crc = (crc << 1) & 0x1F
                }
            }
        }
        return crc & 0x1F
    }
}
