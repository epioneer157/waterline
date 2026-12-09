import SwiftUI
import WebKit
struct ReferenceHost:UIViewRepresentable {
    let screen:String
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration()
        let seed="localStorage.setItem('waterline1',JSON.stringify({cap:32,left:24,goal:64,fill:1,logs:[{id:1,fill:1,oz:8,time:new Date().setHours(9,41,0,0)}]}));"
        config.userContentController.addUserScript(WKUserScript(source:seed,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let js="document.getElementById('"+screen+"-tab')?.click();"
        config.userContentController.addUserScript(WKUserScript(source:js,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        let web=WKWebView(frame:.zero,configuration:config)
        let url=Bundle.main.url(forResource:"index",withExtension:"html")!
        web.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
        return web
    }
    func updateUIView(_ view:WKWebView,context:Context){}
}
