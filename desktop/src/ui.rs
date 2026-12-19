slint::slint! { #[edition = "1.19"]
import { ListView, TextEdit } from "std-widgets.slint";
export global Palette { in-out property<bool> light; }
export struct Entry { flag:image, name:string, note:string, chosen:bool, action:string, }
export component Tray inherits SystemTrayIcon {
    icon: @image-url("../../assets/app_icon.png");
    tooltip: "Kazenlo";
    callback restore();
    callback exit-app();
    clicked => { root.restore(); }
    Menu {
        MenuItem { title:"打开 Kazenlo"; activated => { root.restore(); } }
        MenuItem { title:"停止内核并退出"; activated => { root.exit-app(); } }
    }
}

component Label inherits Text {
    color:Palette.light ? #16253c : #f3f5fc;
    font-size:15px;
    vertical-alignment:center;
    overflow:elide;
}
component Sub inherits Label { color:Palette.light ? #516481 : #abb6cb; font-size:13px; }
component Panel inherits Rectangle {
    in property <bool> glass:true;
    border-radius:22px;
    background:Palette.light ? (glass ? #ffffffed : #ffffff) : glass ? @linear-gradient(135deg,#253249 0%,#1c263a 44%,#1a2438 83%,#222d41 100%) : #1b2231;
    border-width:glass ? 1px : 0px;
    border-color:#ffffff20;
    @children
}
component Action inherits Rectangle {
    in property <string> hint;
    in property <bool> enabled:true;
    in property <bool> selected:false;
    callback invoke();
    accessible-role:button;
    accessible-label:hint;
    accessible-action-default => { if(root.enabled){root.invoke();} }
    accessible-enabled:enabled;
    forward-focus:focus;
    border-radius:12px;
    border-color:focus.has-focus ? #87c4ff : #00000000;
    border-width:1px;
    background:Palette.light ? (mouse.pressed ? #2464ab30 : selected ? #3574df22 : mouse.has-hover && enabled ? #3478e818 : transparent) : mouse.pressed ? #ffffff22 : selected ? #416ac55e : mouse.has-hover && enabled ? #ffffff10 : transparent;
    opacity:enabled ? 1 : 0.52;
    focus := FocusScope {
            enabled:root.enabled;
            key-pressed(e) => {
                if(e.text==Key.Return || e.text==" "){root.invoke();return accept;}
                return reject;
            }
    }
    @children
    mouse := TouchArea {
        enabled: root.enabled;
        mouse-cursor:root.enabled ? pointer : default;
        clicked => {root.invoke();}
    }
}
component Field inherits Rectangle {
    in property<string> prompt;
    in property<bool> secret:false;
    in-out property<string> value <=> editor.text;
    callback accepted();
    callback changed(string);
    border-radius:11px;height:38px;background:Palette.light ? #fafcff : #10192c;
    border-width:1px;border-color:editor.has-focus ? #5896f8 : Palette.light ? #cadaed : #ffffff24;
    if value=="": Sub {x:12px;width:parent.width - 24px;height:100%;text:root.prompt;}
    editor:= TextInput {
        x:12px;width:parent.width - 24px;height:100%;font-size:14px;color:Palette.light ? #15233a : #f5f7ff;
        single-line:true;vertical-alignment:center;
        input-type:root.secret ? password : text;
        accepted=>{root.accepted();}
        edited=>{root.changed(self.text);}
    }
}
component Button inherits Action {
    in property <string> caption;
    in property <bool> primary:false;
    hint:caption;
    height:36px;
    border-radius:18px;
    Rectangle {
        border-radius:18px;
        background:root.primary ? #1964cf : Palette.light ? #e4edf9 : #ffffff13;
        border-width:1px;
        border-color:#ffffff22;
    }
    Label {color:root.primary ? white : Palette.light ? #16253c : #f1f5ff;text:root.caption;font-size:14px;font-weight:600;horizontal-alignment:center;}
}
component Toggle inherits Rectangle {
    in property <bool> active;
    width:44px; height:26px; border-radius:13px;
    background:active ? #36c976 : #485165;
    Rectangle {x:root.active ? 21px : 3px;y:3px;width:20px;height:20px;border-radius:10px;background:white;}
}
component Row inherits Action {
    in property <string> name;
    in property <string> note;
    in property <bool> chosen;
    in property <image> flag;
    in property <bool> toggle;
    in property <bool> last;
    hint:name+" "+note;
    height:50px;
    if root.flag.width>0: Image {x:12px;width:22px;height:16px;source:root.flag;}
    Label {x:root.flag.width>0 ? 43px : 12px;width:parent.width*0.62 - self.x;height:100%;text:root.name;font-size:14px;}
    if !toggle: Sub {
        x:parent.width*0.62;width:parent.width*0.38 - (root.chosen ? 36px : 12px);height:100%;horizontal-alignment:right;
        text:root.note;color:Palette.light ? (root.chosen ? #075fbe : #415775) : root.chosen ? #66b3ff : #c4cfe3;
    }
    if chosen && !toggle: Text {x:parent.width - 28px;width:20px;height:100%;vertical-alignment:center;font-family:"Segoe MDL2 Assets";font-size:15px;color:Palette.light ? #0960c8 : #67b7ff;text:"\u{e73e}";}
    if toggle: Toggle { x:parent.width - 56px;y:(parent.height - self.height)/2;active:root.chosen; }
    if !last: Rectangle {x:12px;y:parent.height - 1px;width:parent.width - 24px;height:1px;background:Palette.light ? #27325819 : #ffffff12;}
}
component Stat inherits VerticalLayout {
    in property <string> name;
    in property <string> value;
    Sub {text:root.name;}
    Label {text:root.value;font-size:19px;font-weight:600;}
}

export component Desktop inherits Window {
    title:"Kazenlo · Windows Preview";
    icon:@image-url("../../assets/app_icon.png");
    default-font-family:"Microsoft YaHei UI";
    background:Palette.light ? #edf2f9 : #0e1422;
    preferred-width:1120px; preferred-height:740px; min-width:760px; min-height:620px;
    in-out property <int> page:0;
    in property <bool> running;
    in-out property <bool> busy;
    in property <bool> proxy;
    in property <bool> tun;
    in property <bool> glass:true;
    in property <bool> testing;
    in property<bool> fetching;
    in property<bool> paused;
    in-out property<bool> editing;
    in-out property<string> draft;
    in-out property<string> kind;
    in property<[string]> rule-lines;
    in-out property<bool> raw-mode;
    callback rule-op(string,int,string);
    in property<bool> sorted;
    in property<bool> managed;
    in property<bool> remote;
    private property<string> input;
    private property<bool> renaming;
    private property<bool> removing;
    private property<length> list-top:page==2 ? 164px : page==7 || page==1 || page==3 || page==4 || page==5 ? 112px : 62px;
    function submit(){
        if(root.input!="" && !root.fetching){
            root.command((root.page==7 ? "probe:" : root.renaming ? "rename:" : "import:")+root.input);
            root.input="";root.renaming=false;
        }
    }
    in property <string> status:"已停止";
    in property <string> message;
    in property <string> mode:"规则模式";
    in property <image> blank;in property <image> current-flag;
    in property <string> current:"未连接";

    in property <string> download:"0 B/s";
    in property <string> upload:"0 B/s";
    in property <string> total-down:"0 B";
    in property <string> total-up:"0 B";
    in property <string> active-count:"0";
    in property <string> endpoint;
    in property <image> chart;
    in property <[Entry]> nodes;
    in property <[Entry]> entries;
    in property <string> subtitle;
    in property <string> tool;
    callback command(string);
    private property <[string]> titles:["概览","代理","配置","规则","连接","日志","工具","设置"];
    private property <[string]> glyphs:["\u{e80f}","\u{e774}","\u{e8b7}","\u{e8fd}","\u{e968}","\u{e9f9}","\u{e90f}","\u{e713}"];
    private property <[color]> colors:[#348af6,#21b878,#8562fd,#ee9136,#e55777,#4d92df,#726ded,#657189];
    private property <bool> slim:self.width<930px;
    private property <length> rail:slim ? 145px : 206px;
    private property <length> gap:slim ? 16px : 24px;
    private property <length> top:message=="" ? 78px : 112px;
    private property <length> half:(body.width - gap)/2;
    private property <length> bottom:max(194px,min(254px,self.height*0.34));
    private property <length> item-h:(bottom - 12px)/4;
    private property <bool> ready:running && !busy;
    function go(n:int) {if root.editing {return;}root.input="";root.renaming=false;root.removing=false;root.page=n;root.command("page:"+n);}
    if glass: Rectangle {background:Palette.light ? @linear-gradient(128deg,#dae7ff,#edf3fa,#dcf4ef) : @linear-gradient(128deg,#172545 0%,#0d1424 43%,#101724 76%,#113039 100%);}
    Panel {
        x:10px;y:10px;width:root.rail - 10px;height:root.height - 20px;
        glass:root.glass;
        background:Palette.light ? #f8faffdd : root.glass ? @linear-gradient(163deg,#253557 0%,#17233a 39%,#17213a 76%,#343163 100%) : #161e2e;
        border-color:#ffffff27;
        Image {x:root.slim ? 11px : 18px;y:23px;width:30px;height:30px;source:@image-url("../../assets/app_icon.png");}
        Label {x:root.slim ? 46px : 58px;y:20px;height:36px;font-size:root.slim ? 16px : 21px;font-weight:700;text:"Kazenlo";}
        for title[i] in root.titles: Action {
            x:8px; y:i==7 ? parent.height - 60px : 82px + i * 52px;
            width:parent.width - 16px;height:46px;
            hint:title;selected:root.page==i;
            invoke=>{root.go(i);}
            if root.glass && root.page==i: Rectangle {
                border-radius:12px;background:@linear-gradient(165deg,#689aff3a,#256cf835);
                border-color:#9ccfff65;border-width:1px;
            }
            Rectangle {
                x:root.slim ? 9px : 14px;y:10px;width:26px;height:26px;border-radius:8px;
                background:root.colors[i];
                Text {text:root.glyphs[i];font-family:"Segoe MDL2 Assets";font-size:16px;color:white;horizontal-alignment:center;vertical-alignment:center;}
            }
            Label {x:root.slim ? 46px : 54px;height:100%;text:title;font-size:16px;font-weight:root.page==i ? 600 : 400;}
        }
    }
    body := Rectangle {
        x:root.rail + root.gap;width:root.width - self.x - root.gap;height:root.height;
        Label {x:0;y:0;text:root.titles[root.page];font-size:27px;font-weight:700;height:78px;}
        Sub {x:90px;width:parent.width - 310px;y:0;height:78px;text:root.endpoint;}
        Rectangle { x:parent.width - 201px;y:35px;width:9px;height:9px;border-radius:5px;background:root.busy ? #f6b956 : root.running ? #52e198 : #8491a3;}
        Label { x:parent.width - 183px;y:0;height:78px;width:80px;text:root.status;font-size:14px;}
        Button { x:parent.width - 92px;y:21px;width:92px;enabled:!root.busy;primary:!root.running;
            caption:root.running ? "停止" : "启动";invoke=>{root.busy=true;root.command("power");}
        }
        if root.message!="": Action {
            y:71px;width:parent.width;height:34px;hint:root.message;
            Label {x:6px;width:parent.width - 12px;height:100%;font-size:13px;color:Palette.light ? #894306 : #ffc781;text:root.message+"   ×";}
            invoke=>{root.command("dismiss");}
        }
        if root.page==0: Panel {
            y:root.top;width:parent.width;height:root.height - root.top - root.bottom - 74px;
            glass:root.glass;
            for name[i] in ["↓  下载","↑  上传"]: Rectangle {
                x:22px + i*parent.width*0.43;y:15px;width:parent.width*0.42;height:78px;
                Label {x:0;y:0;text:name;color:Palette.light ? (i==0 ? #095ab7 : #a44404) : i==0 ? #68b4ff : #ffb259;font-size:14px;font-weight:600;height:22px;}
                Label {y:23px;height:46px;width:100%;text:i==0 ? root.download : root.upload;font-size:root.slim ? 27px : 34px;font-weight:600;}
            }
            Sub {x:parent.width - 106px;y:15px;height:22px;text:"最近 60 秒";}
            Image {x:20px;y:88px;width:parent.width - 40px;height:parent.height - 161px;source:root.chart;image-fit:fill;}
            HorizontalLayout {
                x:22px;y:parent.height - 64px;width:parent.width - 44px;height:48px;
                Stat {name:"累计下载";value:root.total-down;}
                Stat {name:"累计上传";value:root.total-up;}
                Stat {name:"活跃连接";value:root.active-count;}
            }
        }
        if root.page==0: Rectangle {
            y:root.height - root.bottom - 74px;width:parent.width;height:root.bottom + 54px;
            Label {x:0;y:0;height:54px;text:"网络";font-size:18px;font-weight:600;}
            Label {x:root.half + root.gap;y:0;height:54px;text:"常用节点";font-size:18px;font-weight:600;}
            Action {x:parent.width - 84px;y:9px;width:84px;height:36px;hint:"测速";enabled:root.ready && !root.testing && root.nodes.length>0;
                Label {text:root.testing ? "测速中" : "测速";color:Palette.light ? #095ab7 : #6ab6ff;horizontal-alignment:center;}
                invoke=>{root.command("test");}
            }
            Panel {
                x:0;y:54px;width:root.half;height:root.bottom;glass:root.glass;
                for title[i] in ["当前出口","出站模式","系统代理","TUN 虚拟网卡"]: Row {
                    x:6px;y:6px + i*root.item-h;width:parent.width - 12px;height:root.item-h;
                    flag:i==0 ? root.current-flag : root.blank;name:i==0 ? "当前选择" : title;note:i==0 ? root.current+"  ›" : root.mode+"  ›";
                    enabled:root.ready;toggle:i>=2;chosen:i==2 ? root.proxy : i==3 && root.tun;last:i==3;
                    invoke=>{if(i==0){root.go(1);}else if(i==1){root.go(7);}else{root.busy=true;root.command(i==2 ? "proxy" : "tun");}}
                }
            }
            Panel {
                x:root.half + root.gap;y:54px;width:root.half;height:root.bottom;glass:root.glass;
                for node[i] in root.nodes: Row {
                    x:6px;y:6px + i*root.item-h;width:parent.width - 12px;height:root.item-h;
                    flag:node.flag;name:node.name;note:node.note;chosen:node.chosen;last:i==root.nodes.length - 1;
                    enabled:root.ready;invoke=>{root.command(node.action);}
                }
                if root.nodes.length==0: Action {
                    x:8px;y:8px;width:parent.width - 16px;height:parent.height - 16px;hint:"打开配置";
                    Label {text:root.running ? "暂无策略组，打开配置  ›" : "打开配置  ›";horizontal-alignment:center;color:Palette.light ? #095ab7 : #75baff;}
                    invoke=>{root.go(2);}
                }
            }
        }
        if root.editing: Panel {
            y:root.top;width:parent.width;height:parent.height - root.top - 22px;glass:root.glass;
            Sub{x:18px;y:10px;width:parent.width - 32px;height:32px;text:root.kind=="rules" ? "每行一条 · 方式,匹配值,动作 · 从上往下匹配，MATCH 放最后" : root.kind=="rewrite" ? "YAML · 仅明文 HTTP，正则匹配完整网址，保存后立即生效" : root.kind=="prefs" ? "高级设置 · 运行参数在下次启动内核时生效" : "本地 YAML 副本 · 含节点凭据，请勿分享。保存后不随原订阅更新。";}
            if root.kind=="rules" && !root.raw-mode: ListView{
                x:18px;y:54px;width:parent.width - 36px;height:parent.height - 120px;
                for line[i] in root.rule-lines: Rectangle {
                    height:48px;
                    Label{x:0px;width:40px;height:100%;font-size:12px;text:i+1;}
                    Field{x:40px;y:4px;width:parent.width - 192px;value:line;prompt:"DOMAIN,example.invalid,DIRECT";
                        changed(s)=>{root.rule-op("change",i,s);}}
                    Button{x:parent.width - 146px;y:5px;width:38px;caption:"↑";enabled:i>0;invoke=>{root.rule-op("up",i,"");}}
                    Button{x:parent.width - 102px;y:5px;width:38px;caption:"↓";enabled:i+1<root.rule-lines.length;invoke=>{root.rule-op("down",i,"");}}
                    Button{x:parent.width - 58px;y:5px;width:58px;caption:"删除";invoke=>{root.rule-op("delete",i,"");}}
                }
            }
            if root.kind!="rules" || root.raw-mode: TextEdit{x:18px;y:54px;width:parent.width - 36px;height:parent.height - 120px;text<=>root.draft;font-family:"Consolas";font-size:14px;}
            if root.kind=="rules": Button{x:14px;y:parent.height - 52px;width:60px;caption:root.raw-mode ? "表格" : "原文";invoke=>{root.rule-op("swap",0,"");}}
            if root.kind=="rules" && !root.raw-mode: Button{x:79px;y:parent.height - 52px;width:60px;caption:"添加";invoke=>{root.rule-op("add",0,"");}}
            if root.kind=="rules" && root.managed: Button{x:144px;y:parent.height - 52px;width:112px;caption:"恢复原规则";invoke=>{root.command("ext:original");}}
            Button{x:parent.width - 288px;y:parent.height - 52px;width:96px;caption:"取消";enabled:!root.fetching;invoke=>{root.draft="";root.editing=false;root.rule-op("clear",0,"");}}
            Button{x:parent.width - 180px;y:parent.height - 52px;width:162px;primary:true;caption:root.fetching ? "校验中" : root.kind=="yaml" ? "校验并另存" : "校验并应用";enabled:!root.fetching;invoke=>{if root.kind=="rules" && !root.raw-mode{root.rule-op("save",0,"");}else{root.command((root.kind=="rules" ? "ext:rules:" : root.kind=="rewrite" ? "ext:save:" : root.kind=="prefs" ? "ext:prefs:" : "draft:")+root.draft);}}}
        }
        if root.page!=0 && !root.editing: Panel {
            y:root.top;width:parent.width;height:parent.height - root.top - 22px;glass:root.glass;
            Sub {x:21px;y:8px;height:48px;width:parent.width - 156px;text:root.subtitle;}
            if root.tool!="": Button {
                x:parent.width - 122px;y:14px;width:102px;caption:root.tool;
                enabled:!root.busy && !root.fetching;invoke=>{root.command("tool");}
            }
            if root.page==2 || root.page==7: Rectangle{
                x:18px;y:60px;width:parent.width - 36px;height:40px;
                Field {x:0;width:parent.width - 110px;secret:root.page==2 && !root.renaming;
                    prompt:root.page==7 ? "测速地址 · HTTP(S) 204 或空响应" : root.renaming ? "输入新名称" : "粘贴订阅 URL、Base64 或节点链接";
                    value<=>root.input;accepted=>{root.submit();}
                }
                Button{x:parent.width - 98px;width:98px;primary:true;caption:root.page==7 ? "保存测速" : root.renaming ? "保存名称" : "导入";
                    enabled:!root.fetching && root.input!="";invoke=>{root.submit();}}
            }
            if root.page==2: HorizontalLayout {
                x:18px;y:112px;width:parent.width - 36px;height:36px;spacing:8px;
                Button{caption:"编辑副本";enabled:!root.fetching;invoke=>{root.command("edit");}}
                Button{caption:"批量粘贴";enabled:!root.fetching;invoke=>{root.command("paste");}}
                Button{caption:root.renaming ? "取消" : "重命名";enabled:root.managed;invoke=>{root.input="";root.renaming=!root.renaming;}}
                Button{caption:"定时更新";enabled:root.remote;invoke=>{root.command("interval");}}
                Button{caption:root.removing ? "确认删除" : "删除当前";enabled:root.managed && !root.running && !root.fetching;invoke=>{
                    if root.removing{root.command("delete");}root.removing=!root.removing;
                }}
            }
            if root.page==1 || root.page==3 || root.page==4 || root.page==5: Rectangle {
                x:18px;y:60px;height:40px;width:parent.width - 36px;
                Field {x:0;width:parent.width - (root.page==1 || root.page==3 ? 122px : root.page==5 ? 194px : 0px);prompt:root.page==3 ? "搜索规则或输入域名进行诊断" : "搜索";value<=>root.input;
                    changed(s)=>{root.command("find:"+s);}}
                if root.page==5: Button {x:parent.width - 184px;width:88px;caption:root.paused ? "继续" : "暂停";invoke=>{root.command("pause");}}
                if root.page==5: Button {x:parent.width - 88px;width:88px;caption:"复制";invoke=>{root.command("copy-log");}}
                if root.page==3: Button {x:parent.width - 110px;width:110px;caption:"诊断";enabled:root.ready && root.input!="";invoke=>{root.command("ext:diagnose:"+root.input);}}
                if root.page==1: Button {x:parent.width - 110px;width:110px;caption:root.sorted ? "恢复顺序" : "延迟排序";invoke=>{root.command("sort");}}
            }
            ListView {
                x:8px;y:root.list-top;width:parent.width - 16px;height:parent.height - root.list-top - 12px;
                for entry[i] in root.entries: Rectangle {
                    height:50px;
                    Row {x:0;width:parent.width - (entry.action.starts-with("select:") ? 78px : 0px);
                        flag:entry.flag;name:entry.name;note:entry.note;chosen:entry.chosen;last:i==root.entries.length - 1;
                        enabled:!root.busy;invoke=>{root.removing=false;if(entry.action!=""){root.command(entry.action);}}
                    }
                    if entry.action.starts-with("select:"): Button{
                        x:parent.width - 73px;width:68px;caption:"测速";enabled:!root.testing;
                        invoke=>{root.command("one:"+entry.action);}
                    }
                }
            }
        }
    }
}
}
