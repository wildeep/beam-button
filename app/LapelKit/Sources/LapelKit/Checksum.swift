import Foundation

/// The CRC that the button's STM32 computes: polynomial 0x04C11DB7, initial
/// value 0xFFFFFFFF, no reflection, and no final XOR. Data is padded with zeros
/// to a multiple of 4 and read as little-endian 32-bit words.
func stm32CRC(_ data: Data) -> UInt32 {
    let bytes = [UInt8](data)
    var crc: UInt32 = 0xFFFF_FFFF
    for start in stride(from: 0, to: bytes.count, by: 4) {
        var word: UInt32 = 0
        for offset in 0 ..< 4 where start + offset < bytes.count {
            word |= UInt32(bytes[start + offset]) << (8 * offset)
        }
        crc ^= word
        for _ in 0 ..< 32 {
            crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1
        }
    }
    return crc
}
