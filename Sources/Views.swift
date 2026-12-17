import SwiftUI

let accent = Color(nsColor:.controlAccentColor)
let cardColor = Color(nsColor:.controlBackgroundColor)
let lineColor = Color(nsColor:.separatorColor).opacity(0.58)

func bytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount:n, countStyle:.file).replacingOccurrences(of:"Zero KB",with:"0 B")
}

struct AppImage: View {
    let path: String
    var size: CGFloat
    var body: some View {
        Image(nsImage:NSWorkspace.shared.icon(forFile:path)).resizable()
            .interpolation(.high).frame(width:size,height:size)
    }
}

struct FlowLogo: View {
    var size: CGFloat
    var body: some View {
        Image(nsImage:NSApp.applicationIconImage).resizable().interpolation(.high).frame(width:size,height:size)
    }
}

struct Dot: View {
    let active: Bool?
    var body: some View {
        Circle().fill(active == true ? Color.green : active == false ? Color.orange : Color.secondary.opacity(0.55))
            .frame(width:7,height:7).accessibilityHidden(true)
    }
}

struct AppRow: View {
    @ObservedObject var model:FlowModel
    let app:RouteApp
    var inMenu = false
    var isSelected: Bool { model.selection == app.id && !inMenu }
    var body: some View {
        HStack(spacing:8) {
            Button {
                if inMenu { AppDelegate.shared.show(app.id) }
                else { model.selection = app.id }
            } label: {
                HStack(spacing:8) {
                    AppImage(path:app.path,size:34)
                    VStack(alignment:.leading,spacing:3) {
                        Text(app.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(!app.available ? "应用已移动" : !app.enabled ? "跟随系统" :
                             model.phase == .ready && model.reachable != false ? "通过代理" : model.status)
                            .font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle("代理 \(app.name)",isOn:Binding(get:{app.enabled},set:{model.setEnabled(app.id,$0)}))
                .toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(!app.available && !app.enabled)
                .help(app.enabled ? "关闭该应用的代理" : "开启该应用的代理")
        }
        .padding(.horizontal,10).padding(.vertical,8)
        .background(isSelected ? accent.opacity(0.13) : Color.clear, in:RoundedRectangle(cornerRadius:10))
        .contextMenu {
            Button("打开应用") { model.open(app) }.disabled(!app.available)
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
            Divider()
            Button("从列表移除",role:.destructive) { model.remove(app.id) }
        }
    }
}

struct Endpoint: View {
    @ObservedObject var model:FlowModel
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:"network").font(.system(size:19,weight:.medium)).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    Dot(active:model.reachable)
                    Text(model.reachable == true ? "代理端口可用" : model.reachable == false ? "代理端口离线" : "检查代理端口")
                        .font(.system(size:12,weight:.medium))
                }
                Text(model.endpoint).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            Button { AppDelegate.shared.settings() } label: {
                Image(systemName:"gearshape").font(.system(size:15))
            }.buttonStyle(.plain).foregroundStyle(.secondary).help("代理设置")
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model:FlowModel
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:6) {
                FlowLogo(size:42)
                Text("流向").font(.system(size:22,weight:.bold))
                Spacer()
                Button { model.pick() } label: {
                    Image(systemName:"plus").font(.system(size:13,weight:.semibold)).frame(width:27,height:27)
                        .background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain).help("选择应用  ⌘O")
            }.padding(.leading,14).padding(.trailing,18).padding(.top,46)
            HStack {
                Text("应用列表")
                Spacer()
                Text("\(model.enabled.count) / \(model.prefs.apps.count)").monospacedDigit()
            }.font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                .padding(.horizontal,21).padding(.top,25).padding(.bottom,10)
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(model.prefs.apps) { app in AppRow(model:model,app:app) }
                    Button { model.pick() } label: {
                        Label("拖入或选择应用",systemImage:"plus.circle")
                            .font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                            .frame(maxWidth:.infinity,minHeight:45)
                            .contentShape(Rectangle())
                            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.secondary.opacity(0.38),style:StrokeStyle(lineWidth:1,dash:[4,3])))
                    }.buttonStyle(.plain).padding(.top,5)
                }.padding(.horizontal,11)
            }
            Divider()
            Endpoint(model:model).padding(.horizontal,19).padding(.vertical,19)
        }.frame(width:232).background(.regularMaterial)
    }
}

struct Welcome: View {
    @ObservedObject var model:FlowModel
    var body: some View {
        VStack(spacing:0) {
            Spacer()
            FlowLogo(size:134).padding(.bottom,14)
            Text("把应用拖到这里").font(.system(size:25,weight:.semibold))
            Text("只代理你开启的应用，其他流量沿用系统设置。")
                .font(.system(size:14)).foregroundStyle(.secondary).padding(.top,12)
            Button { model.pick() } label: {
                Label("选择应用…",systemImage:"folder").frame(minWidth:120)
            }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top,26)
            Text("也可以直接拖到程序坞里的小闪电上").foregroundStyle(.secondary).font(.callout).padding(.top,18)
            Spacer()
            Spacer().frame(height:22)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct ActivityGraph:View {
    let rates:[Double]
    var body: some View {
        Canvas { ctx, size in
            let ceiling = max(1024,(rates.max() ?? 0)*1.16)
            for mark in [0.0,0.5,1.0] {
                var p = Path()
                p.move(to:.init(x:0,y:size.height*mark))
                p.addLine(to:.init(x:size.width,y:size.height*mark))
                ctx.stroke(p,with:.color(.secondary.opacity(0.17)),style:StrokeStyle(lineWidth:1,dash:[3,4]))
            }
            var p = Path()
            for (i,v) in rates.enumerated() {
                let point = CGPoint(x:size.width*Double(i)/Double(rates.count-1),y:size.height*(1-v/ceiling))
                if i == 0 { p.move(to:point) } else { p.addLine(to:point) }
            }
            ctx.stroke(p,with:.color(accent),style:StrokeStyle(lineWidth:1.8,lineJoin:.round))
            p.addLine(to:.init(x:size.width,y:size.height))
            p.addLine(to:.init(x:0,y:size.height)); p.closeSubpath()
            ctx.fill(p,with:.linearGradient(.init(colors:[accent.opacity(0.28),accent.opacity(0.035)]),
                                             startPoint:.zero,endPoint:.init(x:0,y:size.height)))
        }.frame(height:56)
    }
}

struct Overview: View {
    let meter:Meter
    private func metric(_ label:String,_ value:String,_ symbol:String,_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Label { Text(label).foregroundStyle(.secondary) } icon: { Image(systemName:symbol).foregroundStyle(color) }
                .font(.system(size:12,weight:.medium))
            Text(value).font(.system(size:21,weight:.semibold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.66)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body: some View {
        VStack(spacing:12) {
            HStack {
                metric("已接收", bytes(meter.received),"arrow.down.left",accent)
                metric("已发送",bytes(meter.sent),"arrow.up.right",.teal)
                metric("活跃连接",String(meter.active),"point.3.connected.trianglepath.dotted",.indigo)
                metric("失败",String(meter.failed),"exclamationmark.circle",meter.failed > 0 ? .orange : .secondary)
            }
            ActivityGraph(rates:meter.samples).padding(.top,5)
            HStack {
                Text("过去 60 秒")
                Spacer()
                Text(bytes(Int64(meter.samples.last ?? 0)) + "/s").monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(19).background(cardColor,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(lineColor))
    }
}

struct LogList: View {
    let meter:Meter
    let emptyText:String
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("连接记录").font(.system(size:16,weight:.semibold))
                Spacer()
                Text("仅本次会话").font(.callout).foregroundStyle(.secondary)
            }
            if meter.destinations.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:"waveform.path.ecg").font(.system(size:26)).foregroundStyle(.tertiary)
                    Text(emptyText).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                HStack(spacing:10) {
                    Text("目标地址").frame(maxWidth:.infinity,alignment:.leading)
                    Text("次数").frame(width:45,alignment:.trailing)
                    Text("总流量").frame(width:85,alignment:.trailing)
                    Text("状态").frame(width:80,alignment:.trailing)
                }.font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(meter.destinations.values.sorted { $0.last > $1.last }) { item in
                            Divider()
                            HStack(spacing:10) {
                                Text(item.id).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth:.infinity,alignment:.leading).help(item.id).textSelection(.enabled)
                                Text("\(item.attempts)").frame(width:45,alignment:.trailing)
                                Text(bytes(item.sent+item.received)).frame(width:85,alignment:.trailing)
                                Text(item.active > 0 ? "传输中" : item.outcome)
                                    .foregroundStyle(item.active > 0 ? Color.green : item.outcome == "已转发" || item.outcome == "建立中" ? Color.secondary : Color.orange)
                                    .frame(width:80,alignment:.trailing)
                            }.font(.system(size:12)).monospacedDigit().padding(.vertical,11)
                        }
                    }
                }
            }
        }.frame(maxHeight:.infinity,alignment:.top)
    }
}

struct Details: View {
    @ObservedObject var model:FlowModel
    let app:RouteApp
    var live: Bool { app.enabled && app.available && model.phase == .ready && model.reachable == true }
    var state: String {
        if !app.available { return "找不到应用，请从访达重新拖入" }
        if !app.enabled { return "已关闭代理，跟随系统" }
        if live { return "已开启代理 · 新建的外网 TCP 连接" }
        return model.status
    }
    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack(spacing:13) {
                AppImage(path:app.path,size:58)
                VStack(alignment:.leading,spacing:6) {
                    Text(app.name).font(.system(size:22,weight:.semibold)).lineLimit(1)
                    HStack(spacing:6) {
                        Dot(active:live ? true : app.enabled ? false : nil)
                        Text(state).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("打开应用") { model.open(app) }.disabled(!app.available)
                Menu {
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                    Divider()
                    Button("从列表移除",role:.destructive) { model.remove(app.id) }
                } label: { Image(systemName:"ellipsis.circle").font(.system(size:16)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
            }
            if app.enabled && app.available {
                if case .error(let message) = model.phase {
                    HStack {
                        Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(message).font(.callout).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        if message.contains("占用") {
                            Button("退出 ProxyBridge 并重试") { model.quitOtherController() }
                        } else if !Bridge.installed {
                            Link("下载安装",destination:URL(string:"https://github.com/InterceptSuite/ProxyBridge/releases/tag/v4.3.0_Macos")!)
                        } else { Button("重试") { model.retry() } }
                    }.padding(12).background(.orange.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
                } else if model.reachable == false {
                    HStack {
                        Text("无法连接 \(model.endpoint)，可关闭此应用的开关恢复系统路径。").font(.callout)
                        Spacer()
                        Button("检查端口") { model.check() }
                    }.padding(12).background(.orange.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
                } else if model.phase == .approval {
                    Text("请在系统设置中允许 ProxyBridge 的网络扩展。").foregroundStyle(.orange)
                }
            }
            Overview(meter:model.meter)
            LogList(meter:model.meter,emptyText:live ? "等待 \(app.name) 发起新的外网连接" : state)
            VStack(alignment:.leading,spacing:5) {
                if model.systemPort != nil && app.enabled {
                    Label("系统代理已开启。发往本机代理端口的连接沿用原路径。",systemImage:"info.circle")
                }
                Label("其他应用、本机、局域网与 UDP 沿用系统设置。",systemImage:"checkmark.shield")
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(.horizontal,29).padding(.top,42).padding(.bottom,23)
    }
}

struct ConfigSheet: View {
    @ObservedObject var model:FlowModel
    @State var port: String
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Label("代理设置",systemImage:"gearshape").font(.title2.bold())
            HStack {
                Text("本机 HTTP 代理")
                Spacer()
                Text("127.0.0.1").monospacedDigit()
                TextField("端口",text:$port).frame(width:73)
            }
            Text("使用支持 CONNECT 的本机代理。端口检查只确认本机服务是否在监听。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            Text("仅代理已开启应用及其内置助手的外网 TCP 连接。规则变更可能让已代理的连接短暂重连。")
                .fixedSize(horizontal:false,vertical:true)
            Text("对 443 端口优先使用 TLS 握手里的公开域名。流向不解密内容，仅在内存中统计连接，退出即清除。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("取消") { model.settings = false }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if let n = UInt16(port), n > 0 { model.settings = false; model.configure(port:n) }
                }.keyboardShortcut(.defaultAction).disabled((UInt16(port) ?? 0) == 0)
            }
        }.frame(width:365).padding(24)
    }
}

struct Dashboard: View {
    @ObservedObject var model:FlowModel
    var body: some View {
        HStack(spacing:0) {
            Sidebar(model:model)
            Divider()
            Group {
                if let app = model.selected { Details(model:model,app:app) }
                else { Welcome(model:model) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(Color(nsColor:.windowBackgroundColor).opacity(0.87))
        }.ignoresSafeArea()
        .overlay {
            if model.dragging {
                ZStack {
                    RoundedRectangle(cornerRadius:17).fill(.thickMaterial)
                        .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(accent,style:StrokeStyle(lineWidth:3,dash:[10,6])))
                    VStack(spacing:12) {
                        FlowLogo(size:112)
                        Text("松开以添加并开启代理").font(.title2.bold())
                        Text("支持同时拖入多个应用").foregroundStyle(.secondary)
                    }
                }.padding(14).allowsHitTesting(false)
            }
        }
        .sheet(isPresented:$model.settings) { ConfigSheet(model:model,port:String(model.prefs.port)) }
        .alert("流向",isPresented:Binding(get:{model.notice != nil},set:{if !$0 {model.notice = nil}})) {
            Button("好") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
    }
}

struct QuickPanel: View {
    @ObservedObject var model:FlowModel
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack(spacing:6) {
                FlowLogo(size:36)
                VStack(alignment:.leading,spacing:3) {
                    Text("流向").font(.headline)
                    Text(model.status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { AppDelegate.shared.pick() } label: { Image(systemName:"plus").frame(width:17,height:17) }.help("添加应用")
                Button { AppDelegate.shared.settings() } label: { Image(systemName:"gearshape").frame(width:17,height:17) }.help("设置")
            }
            Divider()
            if model.prefs.apps.isEmpty {
                Button { AppDelegate.shared.pick() } label: {
                    Label("选择应用…",systemImage:"folder").frame(maxWidth:.infinity,minHeight:29)
                }.buttonStyle(.borderedProminent)
            } else {
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(model.prefs.apps) { app in AppRow(model:model,app:app,inMenu:true) }
                    }
                }.frame(height:CGFloat(min(6,model.prefs.apps.count))*53)
            }
            Divider()
            HStack {
                Button("主窗口") { AppDelegate.shared.show(nil) }
                if !model.enabled.isEmpty { Button("全部关闭") { model.disableAll() }.help("关闭所有应用的代理开关") }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }.controlSize(.small)
        }.padding(14).frame(width:286)
    }
}
