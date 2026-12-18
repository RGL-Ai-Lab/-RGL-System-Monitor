import AppKit
import CoreGraphics
import Foundation
import Darwin
import SystemConfiguration
import IOKit

let root=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/RGL-Open-SystemMonitor")
let preview=CommandLine.arguments.contains("--preview")
let smoke=CommandLine.arguments.contains("--smoke")
let chipName: String = {
 var size = 0
 guard sysctlbyname("machdep.cpu.brand_string",nil,&size,nil,0)==0,size>1 else{return "Apple Silicon"}
 var bytes=[CChar](repeating:0,count:size)
 guard sysctlbyname("machdep.cpu.brand_string",&bytes,&size,nil,0)==0 else{return "Apple Silicon"}
 return String(cString:bytes).replacingOccurrences(of:"Apple ",with:"")
}()
let macmonURL:URL? = {
 let paths:[String?]=[ProcessInfo.processInfo.environment["RGL_MACMON_PATH"],Bundle.main.resourceURL?.appendingPathComponent("macmon").path,"/opt/homebrew/bin/macmon","/usr/local/bin/macmon",root.appendingPathComponent("bin/macmon").path]
 let candidates=paths.compactMap{$0}
 return candidates.first{FileManager.default.isExecutableFile(atPath:$0)}.map{URL(fileURLWithPath:$0)}
}()
let teal=NSColor(calibratedRed:0.557,green:0.855,blue:0.812,alpha:1)
let blue=NSColor(calibratedRed:0.604,green:0.725,blue:0.965,alpha:1)
let amber=NSColor(calibratedRed:0.957,green:0.761,blue:0.486,alpha:1)
let labelColor=NSColor(calibratedRed:0.706,green:0.765,blue:0.796,alpha:1)
let tiny=NSColor(calibratedRed:0.655,green:0.729,blue:0.765,alpha:1)
let ink=NSColor(calibratedRed:0.906,green:0.929,blue:0.945,alpha:1)
func num(_ x:Any?)->Double? { (x as? NSNumber)?.doubleValue }
func str(_ x:Any?)->String? { x as? String }
func fmt(_ x:Double?,_ pattern:String)->String { guard let x=x,x.isFinite else{return "—"};return String(format:pattern,x) }
func pct(_ x:Double?)->String { fmt(x.map{$0*100},"%.0f%%") }
func temp(_ x:Double?)->String { guard let x=x,x>0,x<130 else{return "—"};return fmt(x,"%.1f°C") }
func gib(_ x:Double?)->String {fmt(x.map{$0/1073741824},"%.1f")}
func gb(_ x:Double?)->String {fmt(x.map{$0/1e9},"%.1f")}
func rate(_ x:Double?)->String {guard let x=x,x>=0 else{return "—"};return x>=1e6 ? fmt(x/1e6,"%.2f MB/s"):fmt(x/1000,"%.0f KB/s")}
func command(_ executable:String,_ args:[String])->String? {
 let p=Process(),pipe=Pipe();p.executableURL=URL(fileURLWithPath:executable);p.arguments=args;p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
 do{try p.run()}catch{return nil};let data=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
 return p.terminationStatus==0 ? String(data:data,encoding:.utf8):nil
}
func tokens(_ x:String)->[String]{x.split(whereSeparator:{$0.isWhitespace}).map(String.init)}
class Collector {
 private let queue=DispatchQueue(label:"rgl.monitor.collect",qos:.utility)
 private var process:Process?, pipe:Pipe?, buffer=Data(), lastDisk=Date.distantPast
 private var disks=[[String:Any]](), lastNet:(iface:String,rx:Double,tx:Double,ts:TimeInterval)?
 private var stopping=false
 private var batteryDetails=[String:Any](), lastBattery=Date.distantPast
 private let networkStore=SCDynamicStoreCreate(nil,"RGLSystemMonitor" as CFString,nil,nil)
 private var lastRoute=Date.distantPast,routeIface:String?,lastPrimary:String?,nativeNet:(iface:String,rx:UInt32,tx:UInt32,ts:TimeInterval)?
 var onData:(([String:Any])->Void)?
 func start(){queue.async{self.launch()}}
 func stop(){queue.sync{self.stopping=true;self.pipe?.fileHandleForReading.readabilityHandler=nil;if let p=self.process,p.isRunning{p.terminate()}}}
 private func launch(){
  guard !stopping else{return}
  let p=Process(),pipe=Pipe();self.process=p;self.pipe=pipe;buffer=Data()
  guard let executable=macmonURL else{return};p.executableURL=executable;p.arguments=["pipe","-i","1000"];p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
  pipe.fileHandleForReading.readabilityHandler={[weak self] handle in let data=handle.availableData;guard !data.isEmpty else{return};self?.queue.async{self?.consume(data)}}
  p.terminationHandler={[weak self] _ in self?.queue.asyncAfter(deadline:.now()+5){self?.launch()}}
  do{try p.run()}catch{pipe.fileHandleForReading.readabilityHandler=nil;queue.asyncAfter(deadline:.now()+5){self.launch()}}
 }
 private func disk(_ path:String,_ name:String)->[String:Any]?{
  var s=statfs();guard statfs(path,&s)==0 else{return nil}
  let mount=withUnsafePointer(to:&s.f_mntonname){$0.withMemoryRebound(to:CChar.self,capacity:1024){String(cString:$0)}}
  guard mount==path,s.f_bsize>0,s.f_blocks>0 else{return nil}
  let t=Double(s.f_bsize)*Double(s.f_blocks),f=Double(s.f_bsize)*Double(s.f_bavail)
  return ["name":name,"total":t,"free":f,"used":t-f]
 }
 private func network()->[String:Any]?{
  let primary=(networkStore.flatMap{SCDynamicStoreCopyValue($0,"State:/Network/Global/IPv4" as CFString)} as? [String:Any])?["PrimaryInterface"] as? String
  if routeIface==nil || primary != lastPrimary || Date().timeIntervalSince(lastRoute)>60{
   let r=command("/sbin/route",["-n","get","default"])
   routeIface=r?.split(separator:"\n").first(where:{$0.contains("interface:")}).flatMap{tokens(String($0)).last} ?? primary
   lastPrimary=primary;lastRoute=Date()
  }
  guard let iface=routeIface else{return nil}
  let now=Date().timeIntervalSince1970
  // Wi-Fi uses 32-bit kernel interface counters; modular deltas are safe
  // over our 5-second interval at this interface's negotiated speeds.
  if iface=="en0",let values=wifiCounters(iface){
   let old=nativeNet;nativeNet=(iface,values.0,values.1,now);lastNet=nil
   guard let o=old,o.iface==iface,now>o.ts,now-o.ts<12 else{return ["iface":iface]}
   let rx=Double(values.0 &- o.rx),tx=Double(values.1 &- o.tx),dt=now-o.ts
   // Ignore implausible samples after a driver counter reset.
   guard rx/dt<250_000_000,tx/dt<250_000_000 else{return ["iface":iface]}
   return ["iface":iface,"down":rx/dt,"up":tx/dt]
  }
  nativeNet=nil
  guard let s=command("/usr/sbin/netstat",["-ibn","-I",iface]),let l=s.split(separator:"\n").first(where:{$0.contains("<Link#")}) else{return nil}
  let a=tokens(String(l));guard a.count>9,let rx=Double(a[6]),let tx=Double(a[9]) else{return nil}
  let old=lastNet;lastNet=(iface,rx,tx,now)
  guard let o=old,o.iface==iface,rx>=o.rx,tx>=o.tx,now>o.ts else{return ["iface":iface]}
  return ["iface":iface,"down":(rx-o.rx)/(now-o.ts),"up":(tx-o.tx)/(now-o.ts)]
 }
 private func wifiCounters(_ iface:String)->(UInt32,UInt32)?{
  var head:UnsafeMutablePointer<ifaddrs>?=nil
  guard getifaddrs(&head)==0 else{return nil};defer{freeifaddrs(head)}
  var cur=head
  while let c=cur{let v=c.pointee;defer{cur=v.ifa_next}
   if let a=v.ifa_addr,Int32(a.pointee.sa_family)==AF_LINK,String(cString:v.ifa_name)==iface,let data=v.ifa_data{
    let d=data.assumingMemoryBound(to:if_data.self).pointee;return(d.ifi_ibytes,d.ifi_obytes)
   }
  }
  return nil
 }
 private func consume(_ data:Data){
  buffer.append(data)
  while let i=buffer.firstIndex(of:10){let line=buffer.prefix(upTo:i);buffer.removeSubrange(...i);guard let m=(try? JSONSerialization.jsonObject(with:Data(line))) as? [String:Any] else{continue};sample(m)}
  if buffer.count>1048576{buffer.removeAll()}
 }
 private func batteryInfo()->[String:Any]{
  let service=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"))
  guard service != 0 else{return [:]};defer{IOObjectRelease(service)}
  var o=[String:Any]()
  for (key,name) in [("CycleCount","cycles"),("Voltage","millivolts"),("TimeRemaining","minutes")]{
   if let v=IORegistryEntryCreateCFProperty(service,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? NSNumber{o[name]=v}
  }
  return o
 }
 private func sample(_ m:[String:Any]){
  if Date().timeIntervalSince(lastBattery)>15{batteryDetails=batteryInfo();lastBattery=Date()}

  if Date().timeIntervalSince(lastDisk)>60 {
   disks=[disk("/System/Volumes/Data","Internal storage") ?? disk("/","Internal storage")].compactMap{$0}
   var mounts:UnsafeMutablePointer<statfs>?=nil
   let count=getmntinfo(&mounts,MNT_NOWAIT)
   if count>0,let mounts=mounts{
    for i in 0..<Int(count) {
     var entry=mounts[i]
     guard (entry.f_flags & UInt32(MNT_LOCAL)) != 0 else{continue}
     let path=withUnsafePointer(to:&entry.f_mntonname){$0.withMemoryRebound(to:CChar.self,capacity:1024){String(cString:$0)}}
     guard path.hasPrefix("/Volumes/"),disks.count<4 else{continue}
     if let value=disk(path,"Local volume "+String(disks.count)){disks.append(value)}
    }
   };lastDisk=Date()
  }
  let memory=m["memory"] as? [String:Any] ?? [:],t=m["temp"] as? [String:Any] ?? [:]
  var o:[String:Any]=["ts":Date().timeIntervalSince1970*1000,"disks":disks]
  let pairs:[(String,Any?)]=[("cpu",m["cpu_active_ratio"]),("gpu",m["gpu_active_ratio"]),("cpuTemp",t["cpu_temp_avg"]),("gpuTemp",t["gpu_temp_avg"]),("cpuWatts",m["cpu_power"]),("gpuWatts",m["gpu_power"]),("ram",memory["ram_usage"]),("ramTotal",memory["ram_total"]),("swap",memory["swap_usage"]),("pressure",memory["pressure_level"]),("network",network()),("battery",m["battery_percent"]),("charging",m["battery_charging"]),("plugged",m["battery_plugged"]),("power",m["sys_power"]),("uptime",m["uptime"])]
  for (k,v) in pairs{o[k]=v ?? NSNull()}
  for k in ["cpu_tiers","gpu_freq_mhz","gpu_mem_in_use","gpu_mem_alloc","cpu_scaled_ratio"]{o[k]=m[k] ?? NSNull()}
  o["batteryDetails"]=batteryDetails
  // Metrics stay in memory; no persistent telemetry or network export.
  DispatchQueue.main.async{self.onData?(o)}
 }
}
let green=NSColor(calibratedRed:0.51,green:0.86,blue:0.60,alpha:1)
class MonitorView:NSView {
 var data=[String:Any](){didSet{needsDisplay=true}}
 var samples=[(t:Double,c:Double?,g:Double?,down:Double?,up:Double?)]()
 override var isFlipped:Bool{true}
 let width:CGFloat=210
 let gap:CGFloat=6
 var tierList:[[String:Any]]{let tiers=data["cpu_tiers"] as? [[String:Any]] ?? [];return tiers.sorted{(str($0["label"]) ?? "")>(str($1["label"]) ?? "")}}
 var cpuHeight:CGFloat{let n=tierList.reduce(0){$0+(($1["cores"] as? [[String:Any]])?.count ?? 0)};return 142+CGFloat(tierList.count)*13+CGFloat(n)*12}
 var requiredHeight:CGFloat{let count=(data["disks"] as? [[String:Any]] ?? []).count;return cpuHeight+112+CGFloat(max(count,1))*31+30+92+72+4*gap}
 func ingest(_ d:[String:Any]){
  data=d
  let net=d["network"] as? [String:Any] ?? [:],t=(num(d["ts"]) ?? 0)/1000
  if let last=samples.last,t-last.t>3{samples.removeAll()}
  samples.append((t,num(d["cpu"]),num(d["gpu"]),num(net["down"]),num(net["up"])))
  samples.removeAll{$0.t<t-60};if samples.count>61{samples.removeFirst(samples.count-61)}
 }
 override func draw(_ dirtyRect:NSRect){
  super.draw(dirtyRect)
  let sx=bounds.width/width,sy=bounds.height/requiredHeight
  NSGraphicsContext.saveGraphicsState()
  let transform=AffineTransform(scaleByX:sx,byY:sy);(transform as NSAffineTransform).concat()
  defer{NSGraphicsContext.restoreGraphicsState()}
  let x:CGFloat=10,right:CGFloat=width-10,inner=width-20
  var y:CGFloat=0
  func text(_ s:String,_ at:CGFloat,_ yy:CGFloat,_ size:CGFloat,_ c:NSColor=ink,_ weight:NSFont.Weight = .regular,_ trailing:Bool=false){
   let a=NSAttributedString(string:s,attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight),.foregroundColor:c])
   a.draw(at:NSPoint(x:trailing ? at-a.size().width:at,y:yy))
  }
  func card(_ h:CGFloat){
   let p=NSBezierPath(roundedRect:NSRect(x:0.5,y:y+0.5,width:width-1,height:h-1),xRadius:7,yRadius:7)
   NSColor(calibratedRed:0.024,green:0.032,blue:0.04,alpha:0.32).setFill();p.fill()
   NSColor(calibratedRed:0.55,green:0.75,blue:0.79,alpha:0.18).setStroke();p.lineWidth=1;p.stroke()
  }
  func header(_ title:String,_ suffix:String,_ color:NSColor,_ apple:Bool=false){
   let yy=y+7
   var xx=x
   if apple,let image=NSImage(systemSymbolName:"apple.logo",accessibilityDescription:"Apple"){
    let config=NSImage.SymbolConfiguration(pointSize:13,weight:.medium).applying(NSImage.SymbolConfiguration(paletteColors:[ink]))
    (image.withSymbolConfiguration(config) ?? image).draw(in:NSRect(x:x,y:yy+1,width:14,height:14));xx+=19
   }
   text(title,xx,yy,12,ink,.semibold);text(suffix,right,yy,12,color,.bold,true);y+=25
  }
  func row(_ a:String,_ b:String,_ c:NSColor=ink,_ size:CGFloat=9.5,_ step:CGFloat=14){
   text(a,x,y,size,labelColor);text(b,right,y,size,c,.medium,true);y+=step
  }
  func bar(_ f:Double?,_ color:NSColor,_ xx:CGFloat,_ yy:CGFloat,_ w:CGFloat,_ h:CGFloat=4){
   let p=NSBezierPath(roundedRect:NSRect(x:xx,y:yy,width:w,height:h),xRadius:1.5,yRadius:1.5)
   NSColor(calibratedWhite:0.75,alpha:0.16).setFill();p.fill()
   if let f=f,f.isFinite,f>0{color.setFill();NSBezierPath(roundedRect:NSRect(x:xx,y:yy,width:w*min(1,max(0,f)),height:h),xRadius:1.5,yRadius:1.5).fill()}
  }
  func graph(_ traces:[([(Double,Double?)],NSColor)],_ h:CGFloat,_ maximum:Double){
   let r=NSRect(x:x,y:y,width:inner,height:h)
   NSColor(calibratedWhite:0.02,alpha:0.22).setFill();r.fill()
   NSColor(calibratedRed:0.32,green:0.58,blue:0.61,alpha:0.24).setStroke()
   let grid=NSBezierPath();grid.lineWidth=0.5
   for i in 0...12{let px=r.minX+CGFloat(i)*r.width/12;grid.move(to:NSPoint(x:px,y:r.minY));grid.line(to:NSPoint(x:px,y:r.maxY))}
   for i in 0...3{let py=r.minY+CGFloat(i)*r.height/3;grid.move(to:NSPoint(x:r.minX,y:py));grid.line(to:NSPoint(x:r.maxX,y:py))}
   grid.stroke()
   let end=samples.last?.t ?? 0
   for (points,c) in traces{
    let p=NSBezierPath();p.lineWidth=1;var started=false
    for (t,v) in points{guard let v=v,v.isFinite else{started=false;continue}
     let pt=NSPoint(x:r.maxX-CGFloat(min(60,max(0,end-t)))/60*r.width,y:r.maxY-1-CGFloat(min(1,max(0,v/max(0.000001,maximum))))*(r.height-2))
     if started{p.line(to:pt)}else{p.move(to:pt);started=true}
    };c.setStroke();p.stroke()
   }
   y+=h+4
  }
  let stale=Date().timeIntervalSince1970*1000-(num(data["ts"]) ?? 0)>5000
  let ram=num(data["ram"]),rt=num(data["ramTotal"]),ratio=(rt ?? 0)>0 ? (ram ?? 0)/(rt ?? 1):nil
  let cpu=num(data["cpu"]),gpu=num(data["gpu"])
  // CPU + memory
  let cpuStart=y;card(cpuHeight);header("CPU Meter",chipName,teal)
  row(stale ? "Waiting for data":"CPU · "+String(ProcessInfo.processInfo.activeProcessorCount)+" cores",pct(cpu),stale ? amber:teal,10.5,15)
  bar(cpu,teal,x,y,inner);y+=8
  row("Temperature / power",temp(num(data["cpuTemp"]))+" / "+fmt(num(data["cpuWatts"]),"%.2f W"),amber,9.5,15)
  for tier in tierList {
   let label=str(tier["label"]) ?? "?"
   let color=label.hasPrefix("P") ? blue:green
   let cores=(tier["cores"] as? [[String:Any]] ?? []).sorted{(num($0["core_id"]) ?? 0)<(num($1["core_id"]) ?? 0)}
   text(label=="P" ? "PERFORMANCE":label=="E" ? "EFFICIENCY":"CLUSTER "+label,x,y,9,color,.semibold);text(fmt(num(tier["freq_mhz"]),"%.0f MHz"),right,y,9,color,.medium,true);y+=13
   for (i,c) in cores.enumerated() {
    let load=num(c["active_ratio"])
    text(label+String(i+1),x,y,9.5,color,.medium)
    bar(load,color,x+22,y+4,inner-111,5)
    text(fmt(num(c["freq_mhz"]),"%.0f MHz"),right-36,y,9,labelColor,.regular,true)
    text(pct(load),right,y,9.5,ink,.medium,true);y+=12
   }
  }
  row("RAM",gib(ram)+" / "+gib(rt)+" GiB",blue,9.5,13)
  bar(ratio,(ratio ?? 0)>0.9 ? .systemRed:blue,x,y,inner,5);y+=9
  row("Swap",gib(num(data["swap"]))+" GiB",amber,9,13)
  graph([(samples.map{($0.t,$0.c)},teal)],20,1)
  y=cpuStart+cpuHeight+gap
  // GPU
  let gpuStart=y;card(112);header("GPU Meter",chipName,green)
  row("GPU utilization",pct(gpu),green,10.5,14);bar(gpu,green,x,y,inner);y+=8
  row("Clock / power",fmt(num(data["gpu_freq_mhz"]),"%.0f MHz")+" / "+fmt(num(data["gpuWatts"]),"%.2f W"),green,9,13)
  row("Temperature",temp(num(data["gpuTemp"])),amber,9,13)
  row("GPU memory in use",fmt(num(data["gpu_mem_in_use"]).map{$0/1048576},"%.0f MiB"),blue,9,13)
  graph([(samples.map{($0.t,$0.g)},green)],17,1)
  y=gpuStart+112+gap
  // Local disks: do not enumerate slow network mounts.
  let disks=data["disks"] as? [[String:Any]] ?? [],dh=CGFloat(max(disks.count,1))*31+30,ds=y
  card(dh);header("Drives Meter","SSD",blue)
  if disks.isEmpty{row("No reading","—")}
  for d in disks{
   let f=num(d["free"]),t=num(d["total"]),u=num(d["used"])
   text(str(d["name"]) ?? "SSD",x,y,10,ink,.medium);text(gb(f)+" GB free",right,y,9,teal,.medium,true);y+=13
   bar((t ?? 0)>0 ? (u ?? 0)/(t ?? 1):nil,blue,x,y,inner,4);y+=7
   text(gb(u)+" / "+gb(t)+" GB",x,y,9,labelColor);y+=11
  };y=ds+dh+gap
  // Network
  let ns=y;card(92);let net=data["network"] as? [String:Any] ?? [:]
  header("Network Meter",str(net["iface"]) ?? "—",blue)
  row("↓ Download",rate(num(net["down"])),amber,10,14)
  row("↑ Upload",rate(num(net["up"])),green,10,14)
  let maxNet=max(1000,samples.compactMap{$0.down}.max() ?? 0,samples.compactMap{$0.up}.max() ?? 0)
  graph([(samples.map{($0.t,$0.down)},amber),(samples.map{($0.t,$0.up)},green)],23,maxNet)
  y=ns+92+gap
  // Battery
  card(72);let batt=num(data["battery"]),detail=data["batteryDetails"] as? [String:Any] ?? [:]
  header("Battery Meter",fmt(batt,"%.0f%%"),teal);bar(batt.map{$0/100},teal,x,y,inner,5);y+=9
  let plugged=data["plugged"] as? Bool ?? false, charging=data["charging"] as? Bool ?? false
  row(plugged ? (charging ? "Charging":"AC power"):"On battery",fmt(num(data["power"]),"%.1f W"),teal,9.5,14)
  row("Cycles "+fmt(num(detail["cycles"]),"%.0f"),fmt(num(detail["millivolts"]).map{$0/1000},"%.2f V"),labelColor,9.5,13)
 }
}
class Delegate:NSObject,NSApplicationDelegate{
 let collector=Collector();let view=MonitorView(frame:NSRect(x:0,y:0,width:210,height:680));var window:NSWindow?;var timer:Timer?;var smokeSamples=0
 func applicationDidFinishLaunching(_ n:Notification){
  if macmonURL==nil{let alert=NSAlert();alert.messageText="macmon is required";alert.informativeText="Install macmon with Homebrew: brew install macmon";alert.runModal();NSApp.terminate(nil);return}
  let w=NSWindow(contentRect:view.frame,styleMask:.borderless,backing:.buffered,defer:false)
  w.isOpaque=false;w.backgroundColor = .clear;w.hasShadow=false;w.ignoresMouseEvents=true;w.isReleasedWhenClosed=false
  w.level=NSWindow.Level(rawValue:-1);w.collectionBehavior=[.canJoinAllSpaces,.stationary,.ignoresCycle];w.contentView=view;window=w;place()
  if !smoke{w.orderFrontRegardless()}
  collector.onData={[weak self] d in guard let self=self else{return};self.view.ingest(d);self.place();if smoke{self.smokeSamples+=1;if self.smokeSamples>=3{if let arg=CommandLine.arguments.firstIndex(of:"--screenshot"),CommandLine.arguments.count>arg+1{let bounds=self.view.bounds;if let bitmap=self.view.bitmapImageRepForCachingDisplay(in:bounds){self.view.cacheDisplay(in:bounds,to:bitmap);if let png=bitmap.representation(using:.png,properties:[:]){try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[arg+1]),options:.atomic)}}};print("RGL_SAMPLE_OK");fflush(stdout);NSApp.terminate(nil)}}}
  collector.start();timer=Timer.scheduledTimer(withTimeInterval:3,repeats:true){[weak self] _ in self?.view.needsDisplay=true}
  NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in self?.place()}
 }
 func place(){guard let w=window,let screen=NSScreen.main else{return};let f=screen.visibleFrame;let top=f.maxY-12;let scale=min(1,(f.height-24)/view.requiredHeight);let h=view.requiredHeight*scale;let width=view.width*scale;let x=preview ? f.minX+12:f.maxX-12-width;let r=NSRect(x:x,y:top-h,width:width,height:h);if w.frame != r{w.setFrame(r,display:true)}}
 func applicationWillTerminate(_ n:Notification){collector.stop();timer?.invalidate()}
}
let app=NSApplication.shared;app.setActivationPolicy(.accessory);let delegate=Delegate();app.delegate=delegate;app.run()
