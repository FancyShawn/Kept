import SwiftUI

struct HelpArticle:Identifiable {
    let title:String
    var id:String { title }
    var paragraphs = [String]()
    func matches(_ query:String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || paragraphs.contains { $0.localizedStandardContains(query) }
    }
    static func read(_ file:String) throws -> [Self] {
        guard let url = Bundle.main.url(forResource:file,withExtension:"md") else { throw CocoaError(.fileNoSuchFile) }
        var articles = [Self]()
        for line in try String(contentsOf:url,encoding:.utf8).split(separator:"\n") {
            if line.hasPrefix("#") {
                articles.append(Self(title:String(line.drop(while:{ $0 == "#" || $0 == " " }))))
            } else if !articles.isEmpty {
                var text = String(line)
                if text.hasPrefix("|") {
                    if text.contains("---") { continue }
                    text = text.split(separator:"|").map { $0.trimmingCharacters(in:.whitespaces) }.joined(separator:"  ·  ")
                } else if text.hasPrefix("- ") {
                    text = "•  "+text.dropFirst(2)
                }
                articles[articles.count-1].paragraphs.append(text)
            }
        }
        return articles.filter { !$0.paragraphs.isEmpty }
    }
}

struct HelpCenter:View {
    @ObservedObject var m:Model
    let changes:Bool
    @State private var articles = [HelpArticle]()
    @State private var query = ""
    @State private var failed = false
    @State private var expanded = Set<String>()
    var body:some View {
        HStack {
            Text(changes ? "更新日志" : "帮助中心").font(KeptUI.title)
            Spacer()
            if changes {
                Button("软件更新") { m.settingsPage = .updates }.buttonStyle(ActionStyle())
            } else {
                Button("重新查看使用引导") { m.replayGuide() }.buttonStyle(ActionStyle())
                    .disabled(!m.cat.isMainLibrary || m.updateBlocked)
            }
        }.frame(height:34)
        if !changes {
            TextField("搜索使用手册，例如「去重」「离线」「恢复」",text:$query)
                .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel("搜索使用手册")
        }
        let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let results = articles.filter { $0.matches(search) }
        VStack(alignment:.leading,spacing:12) {
            if failed {
                Label("未能读取随应用附带的文档，请重新安装完整应用。",systemImage:"exclamationmark.triangle")
            } else if results.isEmpty && !search.isEmpty {
                Text("没有匹配的章节，请尝试其他关键词。").foregroundStyle(Color.muted)
            }
            ForEach(results) { article in
                let open = changes || expanded.contains(article.id)
                VStack(alignment:.leading,spacing:12) {
                    if changes { Text(article.title).font(KeptUI.section) }
                    else {
                        Button {
                            if open { expanded.remove(article.id) } else { expanded.insert(article.id) }
                        } label:{
                            HStack {
                                Text(article.title).font(KeptUI.body.weight(.semibold))
                                Spacer()
                                Image(systemName:open ? "chevron.up" : "chevron.down").foregroundStyle(Color.muted)
                            }.frame(minHeight:28).contentShape(Rectangle())
                        }.accessibilityValue(open ? "已展开" : "已收起")
                    }
                    if open || !search.isEmpty {
                        let lines = open ? article.paragraphs : Array(article.paragraphs.filter { $0.localizedStandardContains(search) }.prefix(2))
                        ForEach(Array(lines.enumerated()),id:\.offset) { _,line in
                            Text((try? AttributedString(markdown:line,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(line))
                                .textSelection(.enabled).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            }
        }.task(id:changes) {
            do { articles = try HelpArticle.read(changes ? "CHANGELOG" : "Manual") }
            catch { failed = true }
        }
    }
}
