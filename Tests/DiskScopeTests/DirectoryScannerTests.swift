import Foundation
import XCTest
@testable import DiskScope

final class DirectoryScannerTests: XCTestCase {
    func testFolderSizesAndCountsRollUpToParents() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScopeTests-\(UUID().uuidString)", isDirectory: true)
        let folderA = root.appendingPathComponent("A", isDirectory: true)
        let folderB = folderA.appendingPathComponent("B", isDirectory: true)
        let folderC = root.appendingPathComponent("C", isDirectory: true)

        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderC, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data(repeating: 1, count: 1_000).write(to: folderA.appendingPathComponent("one.bin"))
        try Data(repeating: 2, count: 2_000).write(to: folderB.appendingPathComponent("two.bin"))
        try Data(repeating: 3, count: 3_000).write(to: root.appendingPathComponent("root.bin"))

        let result = try await DirectoryScanner.scan(folder: root) { _ in }
        let folders = Dictionary(uniqueKeysWithValues: result.folders.map { ($0.name, $0) })

        let rootFolder = try XCTUnwrap(folders[root.lastPathComponent])
        let a = try XCTUnwrap(folders["A"])
        let b = try XCTUnwrap(folders["B"])
        let c = try XCTUnwrap(folders["C"])

        XCTAssertEqual(rootFolder.totalBytes, result.items.reduce(0) { $0 + $1.displaySize })
        XCTAssertEqual(rootFolder.fileCount, 3)
        XCTAssertEqual(rootFolder.folderCount, 3)
        XCTAssertEqual(a.fileCount, 2)
        XCTAssertEqual(a.folderCount, 1)
        XCTAssertEqual(a.totalBytes, a.directBytes + b.totalBytes)
        XCTAssertEqual(b.fileCount, 1)
        XCTAssertEqual(c.fileCount, 0)
        XCTAssertEqual(c.totalBytes, 0)
        XCTAssertEqual(result.fileByURL.count, 3)
        XCTAssertEqual(result.filesByCategory[.other]?.count, 3)
        XCTAssertEqual(result.filesByParent[folderA.standardizedFileURL]?.count, 1)
    }

    func testResponsesAPITextExtraction() throws {
        let payload = """
        {
          "output": [{
            "type": "message",
            "content": [{"type": "output_text", "text": "这是分析结果"}]
          }]
        }
        """
        let text = try LLMAnalysisService.outputTextFromResponses(Data(payload.utf8))
        XCTAssertEqual(text, "这是分析结果")
    }
}
