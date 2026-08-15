import Foundation

for path in CommandLine.arguments.dropFirst() {
    do {
        let url = URL(fileURLWithPath: path)
        let data = try url.bookmarkData(
            options: [.minimalBookmark],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        print(path + "\t" + data.base64EncodedString())
    } catch {
        fputs("bookmark failed: \(path): \(error)\n", stderr)
    }
}
