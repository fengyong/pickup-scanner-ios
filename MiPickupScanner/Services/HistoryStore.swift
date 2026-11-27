import Foundation
import UIKit

/// 命中记录：JSON 索引 + 缩略图文件，存在 App 沙盒 Documents 里。
struct HitRecord: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var code: String
    /// exact / shape
    var tier: String
    var timestamp: Date
    /// Documents 下的图片文件名（可空）
    var imageName: String?

    var isShape: Bool { tier == "shape" }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var records: [HitRecord] = []

    /// 最多保留多少条（超出部分连同图片一起清理）
    static let maxCount = 30

    private let indexURL: URL
    private let imagesDir: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        imagesDir = docs.appendingPathComponent("hits", isDirectory: true)
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        indexURL = docs.appendingPathComponent("hits.json")
        load()
    }

    func image(for record: HitRecord) -> UIImage? {
        guard let name = record.imageName else { return nil }
        let url = imagesDir.appendingPathComponent(name)
        return UIImage(contentsOfFile: url.path)
    }

    /// 存图 + 入历史。图片写盘失败也不能拦住记录本身。
    func push(code: String, tier: String, image: UIImage?) -> HitRecord {
        var imageName: String?
        if let image, let data = image.jpegData(compressionQuality: 0.8) {
            let name = "\(UUID().uuidString).jpg"
            do {
                try data.write(to: imagesDir.appendingPathComponent(name))
                imageName = name
            } catch {
                // 磁盘写不进时只记文字记录
            }
        }
        let rec = HitRecord(code: code, tier: tier, timestamp: Date(), imageName: imageName)
        records.insert(rec, at: 0)
        trim()
        save()
        return rec
    }

    func delete(_ record: HitRecord) {
        if let name = record.imageName {
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
        }
        records.removeAll { $0.id == record.id }
        save()
    }

    func clearAll() {
        for r in records {
            if let name = r.imageName {
                try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            }
        }
        records = []
        save()
    }

    private func trim() {
        if records.count > Self.maxCount {
            let overflow = records.count - Self.maxCount
            let dropped = Array(records.suffix(overflow))
            records.removeLast(overflow)
            for r in dropped {
                if let name = r.imageName {
                    try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
                }
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([HitRecord].self, from: data) {
            records = list
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(records) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
