import Foundation

enum DirectoryScanner {
    private struct FolderAccumulator {
        let url: URL
        let parentURL: URL?
        let name: String
        let relativePath: String
        var directBytes: Int64 = 0
        var directFileCount: Int = 0
        var totalBytes: Int64 = 0
        var fileCount: Int = 0
        var folderCount: Int = 0
    }

    static func scan(
        folder: URL,
        onProgress: @escaping @Sendable (ScanProgress) async -> Void
    ) async throws -> ScanResult {
        try await Task.detached(priority: .userInitiated) {
            let startedAt = Date()
            let manager = FileManager.default
            let keys: [URLResourceKey] = [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .fileAllocatedSizeKey,
                .totalFileAllocatedSizeKey,
                .contentModificationDateKey,
                .isHiddenKey
            ]
            let keySet = Set(keys)
            let rootURL = folder.standardizedFileURL
            let basePath = rootURL.path

            var skippedCount = 0
            guard let enumerator = manager.enumerator(
                at: folder,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in
                    skippedCount += 1
                    return true
                }
            ) else {
                throw CocoaError(.fileReadNoPermission)
            }

            var items: [FileItem] = []
            var folderData: [URL: FolderAccumulator] = [
                rootURL: FolderAccumulator(
                    url: rootURL,
                    parentURL: nil,
                    name: rootURL.lastPathComponent,
                    relativePath: ""
                )
            ]
            var totalBytes: Int64 = 0
            var lastUpdate = ContinuousClock.now

            while let enumeratedURL = enumerator.nextObject() as? URL {
                try Task.checkCancellation()

                do {
                    let url = enumeratedURL.standardizedFileURL
                    let values = try url.resourceValues(forKeys: keySet)
                    guard values.isSymbolicLink != true else { continue }

                    if values.isDirectory == true {
                        folderData[url] = FolderAccumulator(
                            url: url,
                            parentURL: url == rootURL ? nil : url.deletingLastPathComponent(),
                            name: url.lastPathComponent,
                            relativePath: relativePath(for: url, basePath: basePath)
                        )
                        continue
                    }

                    guard values.isRegularFile == true else { continue }

                    let logical = Int64(values.fileSize ?? 0)
                    let allocated = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                    let itemRelativePath = relativePath(for: url, basePath: basePath)
                    let item = FileItem(
                        id: url,
                        url: url,
                        name: url.lastPathComponent,
                        relativePath: itemRelativePath,
                        logicalSize: logical,
                        allocatedSize: allocated,
                        modifiedAt: values.contentModificationDate,
                        category: .classify(extension: url.pathExtension),
                        isHidden: values.isHidden ?? url.lastPathComponent.hasPrefix(".")
                    )
                    items.append(item)
                    totalBytes += item.displaySize

                    let parentURL = url.deletingLastPathComponent()
                    if folderData[parentURL] == nil {
                        folderData[parentURL] = FolderAccumulator(
                            url: parentURL,
                            parentURL: parentURL == rootURL ? nil : parentURL.deletingLastPathComponent(),
                            name: parentURL.lastPathComponent,
                            relativePath: relativePath(for: parentURL, basePath: basePath)
                        )
                    }
                    folderData[parentURL]?.directBytes += item.displaySize
                    folderData[parentURL]?.directFileCount += 1

                    // Reading a monotonic clock for every file is surprisingly
                    // expensive on very large directory trees.
                    if items.count.isMultiple(of: 128) {
                        let now = ContinuousClock.now
                        if items.count.isMultiple(of: 1_024) || lastUpdate.duration(to: now) > .milliseconds(180) {
                            lastUpdate = now
                            await onProgress(ScanProgress(fileCount: items.count, bytes: totalBytes, currentName: item.name))
                        }
                    }
                } catch {
                    skippedCount += 1
                }
            }

            await onProgress(ScanProgress(fileCount: items.count, bytes: totalBytes, currentName: ""))

            // Aggregate each folder bottom-up. Every file is counted once in its
            // direct parent, then child totals roll into their ancestors.
            let folderURLsByDepth = folderData.keys.sorted {
                $0.pathComponents.count > $1.pathComponents.count
            }
            for url in folderURLsByDepth {
                guard var value = folderData[url] else { continue }
                value.totalBytes = value.directBytes
                value.fileCount = value.directFileCount
                folderData[url] = value
            }
            for url in folderURLsByDepth where url != rootURL {
                guard let child = folderData[url], let parentURL = child.parentURL else { continue }
                if folderData[parentURL] == nil {
                    folderData[parentURL] = FolderAccumulator(
                        url: parentURL,
                        parentURL: parentURL == rootURL ? nil : parentURL.deletingLastPathComponent(),
                        name: parentURL.lastPathComponent,
                        relativePath: relativePath(for: parentURL, basePath: basePath)
                    )
                }
                folderData[parentURL]?.totalBytes += child.totalBytes
                folderData[parentURL]?.fileCount += child.fileCount
                folderData[parentURL]?.folderCount += child.folderCount + 1
            }

            let folders = folderData.values.map { folder in
                FolderItem(
                    id: folder.url,
                    url: folder.url,
                    parentURL: folder.parentURL,
                    name: folder.name,
                    relativePath: folder.relativePath,
                    totalBytes: folder.totalBytes,
                    directBytes: folder.directBytes,
                    fileCount: folder.fileCount,
                    directFileCount: folder.directFileCount,
                    folderCount: folder.folderCount
                )
            }.sorted {
                if $0.totalBytes == $1.totalBytes {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.totalBytes > $1.totalBytes
            }
            let folderByURL = Dictionary(uniqueKeysWithValues: folders.map { ($0.url, $0) })
            let foldersByParent = Dictionary(grouping: folders.compactMap { folder in
                folder.parentURL == nil ? nil : folder
            }, by: { $0.parentURL! })
            let filesByParent = Dictionary(grouping: items, by: { $0.url.deletingLastPathComponent() })

            // Do expensive aggregation and the initial sort away from the main actor.
            // The UI's default order is largest first, so this result can be displayed
            // immediately without sorting the same data again on the first render.
            items.sort {
                if $0.displaySize == $1.displaySize {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.displaySize > $1.displaySize
            }
            let fileByURL = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
            let filesByCategory = Dictionary(grouping: items, by: \.category)

            var categoryBytes: [FileCategory: Int64] = [:]
            var categoryCounts: [FileCategory: Int] = [:]
            var logicalBytes: Int64 = 0
            var largestFileSize: Int64 = 0
            for item in items {
                categoryBytes[item.category, default: 0] += item.displaySize
                categoryCounts[item.category, default: 0] += 1
                logicalBytes += item.logicalSize
                largestFileSize = max(largestFileSize, item.displaySize)
            }

            let summaries = FileCategory.allCases.compactMap { category -> CategorySummary? in
                guard let bytes = categoryBytes[category], let count = categoryCounts[category] else { return nil }
                return CategorySummary(category: category, bytes: bytes, count: count)
            }.sorted { $0.bytes > $1.bytes }

            return ScanResult(
                items: items,
                folders: folders,
                folderByURL: folderByURL,
                fileByURL: fileByURL,
                foldersByParent: foldersByParent,
                filesByParent: filesByParent,
                filesByCategory: filesByCategory,
                categorySummaries: summaries,
                totalBytes: totalBytes,
                logicalBytes: logicalBytes,
                largestFileSize: largestFileSize,
                skippedCount: skippedCount,
                duration: Date().timeIntervalSince(startedAt)
            )
        }.value
    }

    private static func relativePath(for url: URL, basePath: String) -> String {
        let fullPath = url.path
        guard fullPath.hasPrefix(basePath) else { return url.lastPathComponent }
        var relative = fullPath.dropFirst(basePath.count)
        if relative.first == "/" { relative = relative.dropFirst() }
        return String(relative)
    }
}
