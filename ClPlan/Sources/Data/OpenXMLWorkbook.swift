import Compression
import Foundation

enum WorkbookZIP {
    private static let signatures = (local: 0x04034b50, central: 0x02014b50, end: 0x06054b50)
    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in (value >> 1) ^ (value & 1 == 1 ? 0xedb88320 : 0) }
    }

    private static func checksum(_ bytes: Data) -> Int {
        let checksum = bytes.reduce(UInt32.max) { value, byte in
            (value >> 8) ^ crcTable[Int((value ^ UInt32(byte)) & 255)]
        }
        return Int(checksum ^ UInt32.max)
    }

    static func write(_ files: [(String, Data)]) -> Data {
        var archive = Data(), directory = Data()
        for (name, content) in files {
            let path = Data(name.utf8), crc = checksum(content), offset = archive.count, size = content.count
            archive.add(signatures.local, width: 4)
            for value in [20, 0x800, 0, 0, 33] { archive.add(value) }
            for value in [crc, size, size] { archive.add(value, width: 4) }
            archive.add(path.count)
            archive.add(0)
            archive.append(path)
            archive.append(content)
            directory.add(signatures.central, width: 4)
            for value in [20, 20, 0x800, 0, 0, 33] { directory.add(value) }
            for value in [crc, size, size] { directory.add(value, width: 4) }
            for value in [path.count, 0, 0, 0, 0] { directory.add(value) }
            directory.add(0, width: 4)
            directory.add(offset, width: 4)
            directory.append(path)
        }
        let offset = archive.count
        archive.append(directory)
        archive.add(signatures.end, width: 4)
        for value in [0, 0, files.count, files.count] { archive.add(value) }
        archive.add(directory.count, width: 4)
        archive.add(offset, width: 4)
        archive.add(0)
        return archive
    }

    static func read(_ bytes: Data) throws -> [String: Data] {
        guard (22...50_000_000).contains(bytes.count) else { throw ClPlanError("Excel 文件大小不受支持。") }
        var last = bytes.count - 22
        let first = max(0, last - 65535)
        while last > first {
            if try bytes.number(last, 4) == signatures.end, try bytes.number(last + 20, 2) == bytes.count - last - 22 { break }
            last -= 1
        }
        guard try bytes.number(last, 4) == signatures.end, try bytes.number(last + 20, 2) == bytes.count - last - 22,
              try bytes.number(last + 4, 2) == 0, try bytes.number(last + 6, 2) == 0,
              try bytes.number(last + 8, 2) == bytes.number(last + 10, 2) else { throw ClPlanError("Excel 文件目录无效。") }
        let count = try bytes.number(last + 10, 2)
        let length = try bytes.number(last + 12, 4)
        let start = try bytes.number(last + 16, 4)
        guard count <= 1200, start + length == last else { throw ClPlanError("Excel 文件目录超过限制。") }
        var cursor = start
        var total = 0
        var files: [String: Data] = [:]
        for _ in 0..<count {
            guard cursor + 46 <= last, try bytes.number(cursor, 4) == signatures.central else { throw ClPlanError("Excel 文件目录截断。") }
            let flags = try bytes.number(cursor + 8, 2), method = try bytes.number(cursor + 10, 2), crc = try bytes.number(cursor + 16, 4)
            let packed = try bytes.number(cursor + 20, 4), size = try bytes.number(cursor + 24, 4)
            let nameSize = try bytes.number(cursor + 28, 2), extra = try bytes.number(cursor + 30, 2), comment = try bytes.number(cursor + 32, 2)
            let offset = try bytes.number(cursor + 42, 4)
            guard cursor + 46 + nameSize + extra + comment <= last,
                  let path = String(data: bytes.subdata(in: (cursor + 46)..<(cursor + 46 + nameSize)), encoding: .utf8),
                  !path.hasPrefix("/"), !path.contains("\\"), !path.split(separator: "/").contains("..") else { throw ClPlanError("Excel 包路径无效。") }
            cursor += 46 + nameSize + extra + comment
            guard path.hasPrefix("xl/"), path.hasSuffix(".xml") || path.hasSuffix(".rels") else { continue }
            guard flags & 1 == 0, size <= 40_000_000, total + size <= 120_000_000, files[path] == nil,
                  offset + 30 <= start, try bytes.number(offset, 4) == signatures.local,
                  try bytes.number(offset + 8, 2) == method else { throw ClPlanError("Excel 包受保护、损坏或解压超限。") }
            let dataStart = try offset + 30 + bytes.number(offset + 26, 2) + bytes.number(offset + 28, 2)
            guard dataStart <= start, packed <= start - dataStart else { throw ClPlanError("Excel 压缩内容截断。") }
            let stored = bytes.subdata(in: dataStart..<(dataStart + packed))
            let content: Data
            switch method {
            case 0: content = stored
            case 8: content = try inflate(stored, size: size)
            default: throw ClPlanError("Excel 压缩格式不受支持。")
            }
            guard content.count == size, checksum(content) == crc else { throw ClPlanError("Excel 文件校验失败。") }
            total += size
            files[path] = content
        }
        guard cursor == last else { throw ClPlanError("Excel 文件目录长度无效。") }
        return files
    }

    private static func inflate(_ stored: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        guard !stored.isEmpty else { throw ClPlanError("Excel 压缩内容为空。") }
        var content = Data(count: size)
        let decoded = content.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            stored.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                guard let dst = output.bindMemory(to: UInt8.self).baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, size, src, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decoded == size else { throw ClPlanError("Excel 压缩内容无法解码。") }
        return content
    }
}

private extension Data {
    mutating func add(_ value: Int, width: Int = 2) {
        for index in 0..<width { append(UInt8(truncatingIfNeeded: value >> (8 * index))) }
    }
    func number(_ offset: Int, _ width: Int) throws -> Int {
        guard offset >= 0, offset <= count - width else { throw ClPlanError("Excel 档案结构截断。") }
        return (0..<width).reduce(0) { $0 | (Int(self[offset + $1]) << (8 * $1)) }
    }
}

struct OpenXMLWorkbook {
    struct Sheet {
        var name: String
        var rows: [[String]]
        var hidden = false
        var hidePrimaryKey = false
        var validations: [(range: String, formula: String)] = []
    }

    let sheets: [Sheet]
    let date1904: Bool

    init(bytes: Data) throws {
        let parts = try WorkbookZIP.read(bytes)
        guard let book = parts["xl/workbook.xml"], let links = parts["xl/_rels/workbook.xml.rels"] else { throw ClPlanError("Excel 缺少工作簿目录。") }
        let contents = WorkbookXML()
        try contents.parse(book)
        try contents.parse(links)
        let words = SharedStringXML()
        if let shared = parts["xl/sharedStrings.xml"] { try words.parse(shared) }
        date1904 = contents.date1904
        sheets = try contents.sheets.map { name, id in
            guard let target = contents.paths[id], !target.split(separator: "/").contains("..") else { throw ClPlanError("Excel 工作表引用无效。") }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard path.hasPrefix("xl/worksheets/"), let bytes = parts[path] else { throw ClPlanError("Excel 缺少工作表：\(name)") }
            let reader = WorksheetXML(words: words.values)
            try reader.parse(bytes)
            return Sheet(name: name, rows: reader.rows)
        }
    }

    static func encode(_ sheets: [Sheet], namedRanges: [(name: String, reference: String)] = []) throws -> Data {
        let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let packaging = "http://schemas.openxmlformats.org/package/2006/relationships"
        var files: [(String, Data)] = []
        var references = "", targets = "", overrides = ""
        for (index, sheet) in sheets.enumerated() {
            let number = index + 1
            references += "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(number)\" r:id=\"rId\(number)\"\(sheet.hidden ? " state=\"hidden\"" : "")/>"
            targets += "<Relationship Id=\"rId\(number)\" Type=\"\(office)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
            overrides += "<Override PartName=\"/xl/worksheets/sheet\(number).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            var xml = "<worksheet xmlns=\"\(spreadsheet)\">"
            let columns = sheet.rows.map(\.count).max() ?? 0
            if columns > 0, !sheet.rows.isEmpty { xml += "<dimension ref=\"A1:\(column(columns - 1))\(sheet.rows.count)\"/>" }
            if sheet.hidePrimaryKey {
                xml += "<cols><col min=\"1\" max=\"1\" width=\"18\" hidden=\"1\" customWidth=\"1\"/>"
                if columns > 1 { xml += "<col min=\"2\" max=\"\(columns)\" width=\"20\" style=\"1\" customWidth=\"1\"/>" }
                xml += "</cols>"
            }
            xml += "<sheetData>"
            for (row, cells) in sheet.rows.enumerated() {
                xml += "<row r=\"\(row + 1)\">"
                for (index, value) in cells.enumerated() {
                    guard value.utf16.count <= 32767 else { throw ClPlanError("Excel 单元格文本超过长度限制。") }
                    let style = sheet.hidePrimaryKey && index > 0 ? " s=\"1\"" : ""
                    xml += "<c r=\"\(column(index))\(row + 1)\" t=\"inlineStr\"\(style)><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
                }
                xml += "</row>"
            }
            xml += "</sheetData>"
            if sheet.hidePrimaryKey { xml += "<sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/>" }
            if !sheet.validations.isEmpty {
                xml += "<dataValidations count=\"\(sheet.validations.count)\">"
                for validation in sheet.validations {
                    xml += "<dataValidation type=\"list\" allowBlank=\"1\" showErrorMessage=\"1\" sqref=\"\(validation.range)\"><formula1>\(escape(validation.formula))</formula1></dataValidation>"
                }
                xml += "</dataValidations>"
            }
            files.append(("xl/worksheets/sheet\(number).xml", Data((xml + "</worksheet>").utf8)))
        }
        overrides += "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        targets += "<Relationship Id=\"rIdStyles\" Type=\"\(office)/styles\" Target=\"styles.xml\"/>"
        files.append(("[Content_Types].xml", Data("<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>\(overrides)</Types>".utf8)))
        files.append(("_rels/.rels", Data("<Relationships xmlns=\"\(packaging)\"><Relationship Id=\"rId1\" Type=\"\(office)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)))
        let names = namedRanges.isEmpty ? "" : "<definedNames>" + namedRanges.map { "<definedName name=\"\($0.name)\">\(escape($0.reference))</definedName>" }.joined() + "</definedNames>"
        files.append(("xl/workbook.xml", Data("<workbook xmlns=\"\(spreadsheet)\" xmlns:r=\"\(office)\"><sheets>\(references)</sheets>\(names)</workbook>".utf8)))
        files.append(("xl/_rels/workbook.xml.rels", Data("<Relationships xmlns=\"\(packaging)\">\(targets)</Relationships>".utf8)))
        files.append(("xl/styles.xml", Data("""
        <styleSheet xmlns="\(spreadsheet)"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyProtection="1"><protection locked="0"/></xf></cellXfs>
        </styleSheet>
        """.utf8)))
        return WorkbookZIP.write(files)
    }

    static func column(_ index: Int) -> String {
        var number = index + 1
        var bytes: [UInt8] = []
        while number > 0 {
            number -= 1
            bytes.append(65 + UInt8(number % 26))
            number /= 26
        }
        return String(decoding: bytes.reversed(), as: UTF8.self)
    }

    static func escape(_ text: String) -> String {
        let allowed = text.unicodeScalars.filter { ($0.value >= 32 || [9, 10, 13].contains($0.value)) && ![0xfffe, 0xffff].contains($0.value) }
        return String(String.UnicodeScalarView(allowed)).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "\r", with: "&#13;")
    }
}

private class SafeXML: NSObject, XMLParserDelegate {
    var failure: String?
    func parse(_ bytes: Data) throws {
        guard let source = String(data: bytes, encoding: .utf8),
              !source.localizedCaseInsensitiveContains("<!doctype"),
              !source.localizedCaseInsensitiveContains("<!entity") else { throw ClPlanError("Excel XML 编码或结构不受支持。") }
        let parser = XMLParser(data: bytes)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), failure == nil else { throw ClPlanError(failure ?? "Excel XML 无效。") }
    }
    func reject(_ parser: XMLParser, _ reason: String) { failure = reason; parser.abortParsing() }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {}
    func parser(_ parser: XMLParser, foundCharacters string: String) {}
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {}
}

private final class WorkbookXML: SafeXML {
    var sheets: [(String, String)] = []
    var paths: [String: String] = [:]
    var date1904 = false
    override func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "sheet", let id = attributes["r:id"], let title = attributes["name"] { sheets.append((title, id)) }
        if name == "Relationship", let id = attributes["Id"], let target = attributes["Target"], attributes["TargetMode"] != "External" { paths[id] = target }
        if name == "workbookPr" { date1904 = ["1", "true"].contains(attributes["date1904"] ?? "") }
    }
}

private final class SharedStringXML: SafeXML {
    var values: [String] = []
    private var value = ""
    private var inside = false
    private var reading = false
    override func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "si" { inside = true; value = "" }
        if name == "t", inside { reading = true }
    }
    override func parser(_ parser: XMLParser, foundCharacters string: String) { if reading { value += string } }
    override func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "t" { reading = false }
        if name == "si" { inside = false; values.append(value) }
    }
}

private final class WorksheetXML: SafeXML {
    var rows: [[String]] = []
    private var row: [String] = []
    private var value = ""
    private var text = false
    private var cell = false
    private var type = ""
    private var column = 0
    private var rowNumber = 0
    private var formula = false
    private let words: [String]

    init(words: [String]) { self.words = words }

    override func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if element == "row" {
            row = []
            rowNumber = Int(attributes["r"] ?? "") ?? rows.count + 1
        }
        if element == "c" {
            let letters = (attributes["r"] ?? "").utf8.prefix { (65...90).contains($0) }
            guard letters.count <= 3 else { reject(parser, "Excel 列号无效。"); return }
            let index = letters.isEmpty ? row.count : letters.reduce(0) { $0 * 26 + Int($1) - 64 } - 1
            guard (0..<256).contains(index) else { reject(parser, "Excel 列数量超过限制。"); return }
            column = index
            type = attributes["t"] ?? ""
            cell = true
            formula = false
            value = ""
        }
        if cell && element == "f" { formula = true }
        if cell && (element == "v" || element == "t") { text = true }
    }
    override func parser(_ parser: XMLParser, foundCharacters string: String) { if text { value += string } }
    override func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if element == "v" || element == "t" { text = false }
        if element == "c", cell {
            cell = false
            while row.count <= column { row.append("") }
            if formula { row[column] = "\u{0001}" }
            else if type == "s" {
                guard let index = Int(value), words.indices.contains(index) else { reject(parser, "Excel 共享文本引用无效。"); return }
                row[column] = words[index]
            } else { row[column] = value }
        }
        if element == "row", !row.allSatisfy(\.isEmpty) {
            guard rowNumber > rows.count, rowNumber <= 10004 else { reject(parser, "Excel 行号无效或超过 10,000 条数据。"); return }
            while rows.count < rowNumber - 1 { rows.append([]) }
            rows.append(row)
        }
    }
}
