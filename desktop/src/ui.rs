slint::slint! { #[edition = "1.19"]
import { ListView, TextEdit } from "std-widgets.slint";
export global Palette { pure callback lens(float,float,float,float,bool,float)->image; in-out property<bool> light; }
export struct FormRow { key:string, title:string, ty:string, content:string, depth:int, entry:bool, secret:bool, optional:bool, origin:int }
export struct Entry { online:bool,scheduled:bool,quota:string, usage:float, expires:string, delay:int, flag:image, name:string, note:string, chosen:bool, action:string, }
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
    background:glass ? transparent : Palette.light ? #ffffff : #1b2231;
    if glass: Image {
        width:100%;height:100%;image-fit:fill;
        source:Palette.lens(root.absolute-position.x/1px,root.absolute-position.y/1px,root.width/1px,root.height/1px,Palette.light,1);
    }
    if glass: Rectangle {
        border-radius:22px;
        background:@linear-gradient(125deg,#ffffff0d,#ffffff01 45%,#ffffff06);
        tracker := TouchArea {}
        if tracker.has-hover: Rectangle {
            x:max(2px,min(parent.width - self.width - 2px,tracker.mouse-x - self.width/2));
            y:1px;width:min(parent.width - 4px,150px);height:2px;
            background:@linear-gradient(90deg,transparent,#ffffff96,transparent);
        }
    }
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
    clip:true;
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
        single-line:true;wrap:no-wrap;vertical-alignment:center;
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
component Usage inherits Rectangle {
    in property<float> value;
    in property<string> expiry;
    height:17px;
    if value>=0:Rectangle{x:0;y:7px;height:4px;width:max(0px,parent.width - (root.expiry=="" ? 0px : 115px));border-radius:2px;background:#7d96b644;
        Rectangle{x:0;width:parent.width*root.value;height:4px;border-radius:2px;background:#409afa;}
    }
    if expiry!="":Rectangle{x:parent.width - 109px;width:109px;height:17px;border-radius:8px;background:#438de626;
        Sub{text:"到期 "+root.expiry;font-size:11px;horizontal-alignment:center;}
    }
}
component Row inherits Action {
    in property <string> name;
    in property <string> note;
    in property <bool> chosen;
    in property <image> flag;
    in property<int> delay;
    in property <bool> toggle;
    in property <bool> last;
    hint:name+" "+note;
    height:50px;
    if root.flag.width>0: Image {x:12px;width:22px;height:16px;source:root.flag;}
    Label {x:root.flag.width>0 ? 43px : 12px;width:parent.width*0.62 - self.x;height:100%;text:root.name;font-size:14px;}
    if !toggle: Sub {
        x:parent.width*0.62;width:parent.width*0.38 - (root.chosen ? 36px : 12px);height:100%;horizontal-alignment:right;
        text:root.note;color:root.delay<0 || root.delay>250 ? (Palette.light ? #a52935 : #ff9797) : root.delay>=100 ? (Palette.light ? #925000 : #ffb95f) : root.delay>0 ? (Palette.light ? #007553 : #58dfae) : Palette.light ? (root.chosen ? #075fbe : #415775) : root.chosen ? #66b3ff : #c4cfe3;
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
    title:"Kazenlo";
    icon:@image-url("../../assets/app_icon.png");
    default-font-family:"Microsoft YaHei UI";
    background:Palette.light ? #edf2f9 : #0e1422;
    preferred-width:1120px; preferred-height:740px; min-width:760px; min-height:620px;
    in-out property <int> page:0;
    in property <string> mem-total:"—";
    in property<string> mem-web; in property<float> web-fraction;
    in property <string> mem-core:"—";
    in property <string> mem-ui:"—";
    in property <float> fraction;
    in property <string> socks;
    in property <string> mixed;
    in property <string> control;
    in property <string> kernel;
    private property <length> side:min(340px,body.width*0.39);
    private property <length> upper:root.height - root.top - root.bottom - 74px;
    in property <bool> running;
    in-out property <bool> busy;
    in property <bool> proxy;
    in property <bool> tun;
    in property <bool> glass:true;
    in property<bool> network;
    in property<bool> measuring;
    in property <bool> testing;
    in property<bool> fetching;
    in property<bool> validating;
    in property<bool> paused;
    in-out property<bool> editing;
    in-out property<string> draft;
    private property<string> diag-port:"443";
    private property<int> which-rule;
    in-out property<string> kind;
    in property<[FormRow]> fields;
    in-out property<string> form-error;
    private property<bool> form:kind=="rewrite" || kind=="prefs" || kind=="native" || kind=="toml";
    callback form-op(string,int,string);
    in property<[string]> rule-lines;
    in-out property<bool> raw-mode;
    callback rule-op(string,int,string);
    in property<bool> sorted;
    in property<bool> managed;
    in property<bool> remote;
    private property<string> input;
    in-out property<string> initial;
    in-out property<string> target-id;
    in-out property<bool> modified;
    in property<string> summary;
    in property<bool> privacy;
    private property<bool> shield:root.privacy;
    changed privacy => {root.shield=root.privacy;}
    private property<string> rename-id;
    private property<string> delete-id;
    private property<bool> renaming;
    private property<int> pending-page:-2;
    private property<bool> locked:root.validating || root.fetching || root.busy;
    function leave(n:int){
        root.pending-page=-2;root.editing=false;root.target-id="";root.initial="";root.draft="";root.modified=false;
        root.rule-op("clear",0,"");root.form-op("clear",0,"");
        if n>=0 {root.navigate(n);}
    }
    function request-leave(n:int){
        if !root.locked {
            if root.modified || root.initial!=root.draft {root.pending-page=n;}else{root.leave(n);}
        }
    }
    private property<bool> removing;
    private property<length> list-top:page==6 && network ? 112px : page==2 ? 164px : page==7 || page==1 || page==3 || page==4 || page==5 ? 112px : 62px;
    function submit(){
        if(root.input!="" && !root.fetching && !root.validating){
            root.command((root.page==7 ? "probe:" : root.renaming ? "card:rename:"+root.rename-id+":" : "import:")+root.input);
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
    out property <float> plot-w:(body.width - root.side - root.gap - 40px)/1px;
    out property <float> plot-h:(root.upper - 161px)/1px;
    private property <int> columns:self.width>=1640px ? 4 : self.width>=1290px ? 3 : 2;
    in property <image> chart;
    in property <[Entry]> nodes;
    in property <[Entry]> entries;
    in property <int> groups-len;
    private property<bool> wide-config: page==2 && self.width>=1080px;
    private property <bool> grid: page==1 && self.width>=960px && entries.length>groups-len;
    in property <string> subtitle;
    in property <string> tool;
    pure callback inspect(image,float,float,float,float,bool)->image;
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
    function go(n:int) {if root.editing {root.request-leave(n);return;}root.navigate(n);}
    function navigate(n:int){root.delete-id="";root.shield=root.privacy;root.input="";root.renaming=false;root.removing=false;root.page=n;root.command("page:"+n);}
    if glass: Rectangle {x:0;y:0;width:100%;height:100%;Image {width:100%;height:100%;image-fit:fill;source:Palette.lens(0,0,parent.width/1px,parent.height/1px,Palette.light,0);}}
    Panel {
        x:10px;y:10px;width:root.rail - 10px;height:root.height - 20px;
        glass:root.glass;
        background:root.glass ? transparent : Palette.light ? #f8faff : #161e2e;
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
        Button { x:parent.width - 92px;y:21px;width:92px;enabled:!root.locked;primary:!root.running;
            caption:root.running ? "停止" : "启动";invoke=>{root.busy=true;root.command("power");}
        }
        if root.message!="": Action {
            y:71px;width:parent.width;height:34px;hint:root.message;
            Label {x:6px;width:parent.width - 12px;height:100%;font-size:13px;color:Palette.light ? #894306 : #ffc781;text:root.message+"   ×";}
            invoke=>{root.command("dismiss");}
        }
        if root.page==0: Panel {
            x:0;y:root.top;width:parent.width - root.side - root.gap;height:root.upper;
            glass:root.glass;
            for name[i] in ["↓  下载","↑  上传"]: Rectangle {
                x:18px + i*parent.width*0.49;y:15px;width:parent.width*0.47;height:78px;
                Label {x:0;y:0;text:name;color:Palette.light ? (i==0 ? #095ab7 : #a44404) : i==0 ? #68b4ff : #ffb259;font-size:14px;font-weight:600;height:22px;}
                Label {y:23px;height:46px;width:100%;text:i==0 ? root.download : root.upload;font-size:parent.width<180px ? 19px : parent.width<238px ? 25px : 32px;font-weight:600;}
            }
            if !root.slim: Sub {x:parent.width - 106px;y:15px;height:22px;text:"最近 60 秒";}
            plot := Image {x:20px;y:88px;width:parent.width - 40px;height:parent.height - 161px;source:root.chart;image-fit:fill;}
            hover := TouchArea {x:plot.x;y:plot.y;width:plot.width;height:plot.height;enabled:root.glass;}
            if hover.has-hover && root.glass: Image {
                width:88px;height:60px;
                x:plot.x+max(0px,min(plot.width - self.width,hover.mouse-x - self.width/2));
                y:plot.y+max(0px,min(plot.height - self.height,hover.mouse-y - self.height/2));
                image-fit:fill;
                source:root.inspect(root.chart,(self.x - plot.x + 44px)/1px,(self.y - plot.y + 30px)/1px,plot.width/1px,plot.height/1px,Palette.light);
            }
            HorizontalLayout {
                x:22px;y:parent.height - 64px;width:parent.width - 44px;height:48px;
                Stat {name:"累计下载";value:root.total-down;}
                Stat {name:"累计上传";value:root.total-up;}
                Stat {name:"活跃连接";value:root.active-count;}
            }
        }
        if root.page==0: Panel {
            x:parent.width - root.side;y:root.top;width:root.side;height:root.upper;glass:root.glass;
            private property<length> pad:min(19px,self.width*0.055);
            private property<int> parts:root.mem-web=="" ? 2 : 3;private property<length> step:min(34px,(self.height - 108px)/(parts+3));
            Label {x:parent.pad;y:9px;height:29px;text:"私有提交";font-weight:600;}
            Action {x:parent.width - 90px;y:7px;width:82px;height:32px;hint:"释放工作集";
                Sub {text:"修剪工作集";color:Palette.light ? #095ab7 : #76bcff;horizontal-alignment:center;}
                invoke=>{root.command("trim");}
            }
            Label {x:parent.pad;y:36px;height:33px;font-size:23px;font-weight:700;text:root.mem-total;}
            Rectangle {x:parent.pad;y:75px;height:6px;width:parent.width - 2*parent.pad;border-radius:3px;background:#469dff;
                Rectangle{x:parent.width - self.width;width:parent.width*root.web-fraction;border-radius:3px;background:#af8eec;}
                Rectangle {x:0;width:parent.width*root.fraction;border-radius:3px;background:#27c498;}
            }
            for name[i] in ["AvenRoute 内核","Kazenlo 界面","IP 检测"]: Rectangle {visible:i<parent.parts;
                x:parent.pad;y:85px + i*parent.step;width:parent.width - 2*parent.pad;height:parent.step;
                Rectangle {x:0;y:(parent.height - 8px)/2;width:8px;height:8px;border-radius:4px;background:i==0 ? #27c498 : i==1 ? #469dff : #af8eec;}
                Sub{x:14px;width:parent.width - 88px;text:name;font-size:root.slim ? 11px : 12px;}
                Label {width:100%;horizontal-alignment:right;font-size:12px;text:i==0 ? root.mem-core : i==1 ? root.mem-ui : root.mem-web;}
            }
            Rectangle {x:parent.pad;y:90px + parent.parts*parent.step;width:parent.width - 2*parent.pad;height:1px;background:Palette.light ? #26375622 : #ffffff22;}
            for name[i] in [root.socks=="" ? "Mixed" : "HTTP",root.socks=="" ? "控制" : "SOCKS5","内核"]: Action {
                x:parent.pad - 4px;y:95px + (i+parent.parts)*parent.step;width:parent.width - 2*parent.pad + 8px;height:parent.step;
                hint:i==2 ? "检查更新" : "复制"+name;enabled:i==2 || root.running;
                Sub{x:4px;width:49px;font-size:12px;text:name;}
                Label {x:44px;width:parent.width - 66px;font-size:root.slim ? 11px : 12px;horizontal-alignment:right;
                    text:i==2 ? root.kernel : root.running ? (i==0 ? root.mixed : root.socks=="" ? root.control : root.socks) : "未监听";}
                if root.running || i==2: Image{x:parent.width - 18px;width:15px;height:15px;source:i==2 ? @image-url("refresh.svg") : @image-url("copy.svg");}
                invoke=>{root.command(i==2 ? "check" : i==0 ? "copy-mixed" : root.socks=="" ? "copy-control" : "copy-socks");}
            }
        }
        if root.page==0: Rectangle {
            y:root.height - root.bottom - 74px;width:parent.width;height:root.bottom + 54px;
            Label {x:0;y:0;height:54px;text:"网络";font-size:18px;font-weight:600;}
            Action {x:root.half - 98px;y:9px;width:98px;height:36px;hint:"连通检测";
                Label {text:"连通检测";color:Palette.light ? #095ab7 : #6ab6ff;horizontal-alignment:center;}
                invoke=>{root.input="";root.page=6;root.command("network-overview");}
            }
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
            if root.target-id!="": Button{x:parent.width - 250px;y:7px;width:120px;caption:"另存为副本";enabled:!root.locked;invoke=>{if root.kind=="toml"{root.form-op("copy",0,"");}else{root.command("copy-draft:"+root.draft);}}}
            if root.kind=="yaml" || root.kind=="toml": Button{x:parent.width - 120px;y:7px;width:104px;caption:"保存草稿";enabled:!root.validating && !root.fetching;invoke=>{if root.kind=="toml"{root.form-op("stash",0,"");}else{root.command("stash:yaml:"+root.draft);}}}
            Sub{x:18px;y:10px;width:parent.width - (root.target-id!="" ? 270px : root.kind=="yaml" || root.kind=="toml" ? 142px : 32px);height:32px;text:root.form-error!="" ? root.form-error : root.kind=="batch" ? "批量导入 · 每行一个节点链接，检查后再确认导入" : root.target-id!="" ? "编辑本地配置 · 保存会更新原文件，使用中的配置会同时应用" : root.kind=="native" ? "原生 TOML · 依次匹配，点击切换方式和动作 · 停止内核后可保存" : root.kind=="rules" ? "每行一条 · 方式,匹配值,动作 · 从上往下匹配，MATCH 放最后" : root.kind=="rewrite" ? "YAML · 保存前请核对规则 · cron 使用 UTC 五段式 · 逐行脚本返回字符串" : root.kind=="prefs" ? "高级设置 · 运行参数在下次启动内核时生效" : root.kind=="toml" ? "TOML · 原生 SOCKS5 与 HTTP CONNECT 双端口 · 切换前先停止内核" : "本地 YAML 副本 · 含节点凭据，请勿分享。保存后不随原订阅更新。";}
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
            if root.form && !root.raw-mode: ListView{
                x:14px;y:51px;width:parent.width - 28px;height:parent.height - 116px;
                for f[i] in root.fields: Rectangle {
                    height:f.ty=="multiline" ? 148px : 52px;
                    Rectangle{x:min(f.depth,4)*12px;width:parent.width - self.x - 4px;height:100%;
                        Rectangle{height:1px;y:parent.height - 1px;background:Palette.light ? #10194013 : #fbfcff11;}
                        if f.ty=="rule":HorizontalLayout{
                            padding-top:7px;spacing:5px;
                            Button{width:96px;caption:f.key=="domain" ? "域名" : f.key=="domain_suffix" ? "域名后缀" : f.key=="ip_cidr" ? "IP 网段" : f.key;invoke=>{root.form-op("match",i,"");}}
                            Field{value:f.content;prompt:"匹配值";changed(v)=>{root.form-op("value",i,v);}}
                            Button{width:66px;caption:f.title=="direct" ? "直连" : "拒绝";invoke=>{root.form-op("target",i,"");}}
                            Button{width:38px;caption:"↑";enabled:i>3;invoke=>{root.form-op("up",i,"");}}
                            Button{width:38px;caption:"↓";enabled:i+1<root.fields.length;invoke=>{root.form-op("down",i,"");}}
                            Button{width:54px;caption:"删除";invoke=>{root.form-op("del",i,"");}}
                        }
                        if f.ty!="rule": HorizontalLayout{
                            padding-top:7px;spacing:5px;
                            if f.depth==0: Label{width:176px;height:36px;font-size:13px;text:f.title;}
                            if f.entry:Field{width:min(180px,parent.width*0.31);value:f.key;prompt:"字段名";changed(v)=>{root.form-op("key",i,v);}}
                            if f.depth>0:Button{width:60px;caption:f.ty=="list" ? "列表" : f.ty=="map" ? "分组" : f.ty=="number" ? "数字" : f.ty=="bool" ? "开关" : f.ty=="null" ? "空值" : "文本";invoke=>{root.form-op("type",i,"");}}
                            if f.ty=="multiline":TextEdit{text:f.content;edited=>{root.form-op("value",i,self.text);}}
                            if f.ty=="number" || f.ty=="text":Field{value:f.content;secret:f.secret;prompt:f.optional ? "留空跟随配置" : f.secret ? "用户名:密码" : f.key=="bypass" ? "留空使用默认值" : "填写内容";changed(v)=>{root.form-op("value",i,v);}}
                            if f.ty=="map" || f.ty=="list":Button{caption:f.optional && f.content=="" ? "跟随配置  ·  + 添加覆盖" : "+ 添加子项";invoke=>{root.form-op("add",i,"");}}
                            if f.ty=="null":Sub{text:"空值";height:36px;}
                            if f.ty!="map" && f.ty!="list" && f.ty!="number" && f.ty!="text" && f.ty!="multiline" && f.ty!="null":Button{
                                primary:f.content=="true";caption:(f.content=="" ? "跟随配置" : f.content=="true" ? "开启" : f.content=="false" ? "关闭" : f.ty=="action" ? (f.content=="reject" ? "拒绝" : "直连") : f.content)+"  ⇄";
                                invoke=>{root.form-op("toggle",i,"");}
                            }
                            if f.optional:Button{width:58px;caption:"重置";enabled:f.content!="";invoke=>{root.form-op("reset",i,"");}}
                            if f.depth>0 && !f.entry:Button{width:36px;caption:"↑";invoke=>{root.form-op("up",i,"");}}
                            if f.depth>0 && !f.entry:Button{width:36px;caption:"↓";invoke=>{root.form-op("down",i,"");}}
                            if f.depth>0:Button{width:48px;caption:"删除";invoke=>{root.form-op("del",i,"");}}
                        }
                    }
                }
            }
            if root.form:Button{x:12px;y:parent.height - 52px;width:60px;caption:root.raw-mode ? "表单" : "原文";invoke=>{root.form-op("swap",0,"");}}
            if (root.kind=="native" || root.kind=="toml") && !root.raw-mode:Button{x:76px;y:parent.height - 52px;width:62px;caption:"+ 规则";invoke=>{root.form-op("add-rule",0,"");}}
            if (root.kind!="rules" && !root.form) || root.raw-mode: TextEdit{x:18px;y:54px;width:parent.width - 36px;height:parent.height - 120px;read-only:root.validating || root.fetching || root.pending-page!=-2;text<=>root.draft;font-family:"Consolas";font-size:14px;}
            if root.kind=="rules": Button{x:14px;y:parent.height - 52px;width:60px;caption:root.raw-mode ? "表格" : "原文";invoke=>{root.rule-op("swap",0,"");}}
            if root.kind=="rules" && !root.raw-mode: Button{x:79px;y:parent.height - 52px;width:60px;caption:"添加";invoke=>{root.rule-op("add",0,"");}}
            if root.kind=="rules" && root.managed: Button{x:144px;y:parent.height - 52px;width:112px;caption:"恢复原规则";invoke=>{root.command("ext:original");}}
            if root.kind=="toml": Button{x:143px;y:parent.height - 52px;width:68px;caption:"导出";enabled:!root.validating && !root.fetching;invoke=>{root.form-op("write",0,"");}}
            if root.kind=="toml" && root.target-id=="": Button{x:215px;y:parent.height - 52px;width:106px;caption:"另存并应用";enabled:!root.validating && !root.fetching;invoke=>{root.form-op("apply",0,"");}}
            if root.kind=="yaml" && root.target-id=="": Button{x:16px;y:parent.height - 52px;width:132px;caption:"另存并应用";enabled:!root.validating && !root.fetching;invoke=>{root.command("apply-draft:"+root.draft);}}
            Button{x:parent.width - (root.form && root.kind!="rewrite" ? 237px : 288px);y:parent.height - 52px;width:root.form && root.kind!="rewrite" ? 65px : 96px;caption:"取消";enabled:!root.validating && !root.fetching;invoke=>{root.request-leave(-1);}}
            Button{x:parent.width - 166px;y:parent.height - 52px;width:148px;primary:true;caption:root.fetching || root.validating ? "校验中" : root.kind=="batch" ? "确认导入" : root.target-id!="" ? "保存到原配置" : root.kind=="native" || root.kind=="prefs" ? "校验并保存" : root.kind=="yaml" || root.kind=="toml" ? "校验并另存" : "校验并应用";enabled:!root.validating && !root.fetching;invoke=>{if root.kind=="batch"{root.command("import:"+root.draft);}else if root.form{root.form-op("save",0,"");}else if root.kind=="rules" && !root.raw-mode{root.rule-op("save",0,"");}else{root.command((root.kind=="rules" ? "ext:rules:" : root.kind=="rewrite" ? "ext:save:" : root.kind=="prefs" ? "ext:prefs:" : root.kind=="toml" ? "toml:" : "draft:")+root.draft);}}}
        }
        if root.page!=0 && !root.editing: Panel {
            y:root.top;width:parent.width;height:parent.height - root.top - 22px;glass:root.glass;
            Sub {x:21px;y:8px;height:48px;width:parent.width - (root.page==2 || root.page==5 ? 267px : 156px);text:root.subtitle;}
            if root.page==2:Button{x:parent.width - 234px;y:14px;width:104px;caption:"恢复草稿";enabled:!root.validating && !root.fetching;invoke=>{root.command("restore-draft");}}
            if root.page==5:Button{x:parent.width - 227px;y:14px;width:98px;caption:"展开 / 折叠";invoke=>{root.command("expand-log");}}
            if root.page==7:Button{x:parent.width - 118px;y:14px;width:98px;caption:"高级设置";invoke=>{root.command("ext:advanced");}}
            if root.tool!="": Button {
                x:parent.width - 122px;y:14px;width:102px;caption:root.tool;
                enabled:!root.validating && !root.busy && !root.fetching;invoke=>{root.command("tool");}
            }
            if root.page==2 || root.page==7: Rectangle{
                x:18px;y:60px;width:parent.width - 36px;height:40px;
                if root.page==7:Button{x:parent.width - 193px;width:84px;caption:"默认值";invoke=>{root.input="http://www.gstatic.com/generate_204";}}
                Field {x:0;width:parent.width - (root.page==7 ? 204px : 178px);secret:root.shield && root.page==2 && !root.renaming;
                    prompt:root.page==7 ? "测速地址 · HTTP(S) 204 或空响应" : root.renaming ? "输入新名称" : "粘贴订阅 URL、Base64 或节点链接";
                    value<=>root.input;accepted=>{root.submit();}
                }
                if root.page==2:Button{x:parent.width - 171px;width:65px;caption:root.renaming ? "取消" : root.shield ? "显示" : "隐藏";invoke=>{if root.renaming{root.input="";root.renaming=false;}else{root.shield=!root.shield;}}}
                Button{x:parent.width - 98px;width:98px;primary:true;caption:root.page==7 ? "保存测速" : root.renaming ? "保存名称" : "导入";
                    enabled:!root.validating && !root.fetching && root.input!="";invoke=>{root.submit();}}
            }
            if root.page==6 && root.network: Rectangle {
                x:18px;y:60px;height:40px;width:parent.width - 36px;
                Field {width:parent.width - 211px;x:0;prompt:"输入域名 · DNS 或 TCP 规则";value<=>root.input;}
                Button{x:parent.width - 203px;width:86px;caption:"测规则";enabled:root.ready && root.input!="";invoke=>{root.command("ext:diagnose:443:"+root.input);}}
                Button{x:parent.width - 110px;width:110px;caption:"查询 DNS";enabled:!root.measuring && root.input!="";invoke=>{root.command("measure:dns:"+root.input);}}
            }
            if root.page==2: HorizontalLayout {
                x:18px;y:112px;width:parent.width - 36px;height:36px;spacing:8px;
                Button{caption:"批量粘贴";enabled:!root.locked;invoke=>{root.command("paste");}}
                Button{caption:"新建 YAML";enabled:!root.locked;invoke=>{root.command("new-yaml");}}
                Button{caption:"新建 TOML";enabled:!root.locked;invoke=>{root.command("new-toml");}}
                Button{caption:"直连示例";enabled:!root.locked;invoke=>{root.command("sample");}}
                Button{caption:"导出当前";enabled:!root.locked;invoke=>{root.command("export-config");}}
            }
            if root.page==1 || root.page==3 || root.page==4 || root.page==5: Rectangle {
                x:18px;y:60px;height:40px;width:parent.width - 36px;
                Field {x:0;width:parent.width - (root.page==3 ? 290px : root.page==1 ? 196px : root.page==5 ? 372px : 0px);prompt:root.page==3 ? "搜索规则或输入域名进行诊断" : "搜索";value<=>root.input;
                    changed(s)=>{root.command("find:"+s);}}
                if root.page==5: Button {x:parent.width - 364px;width:76px;caption:"来源";invoke=>{root.command("log-filter");}}
                if root.page==5: Button {x:parent.width - 281px;width:90px;caption:"复制 50 条";invoke=>{root.command("last-log");}}
                if root.page==5: Button {x:parent.width - 184px;width:88px;caption:root.paused ? "继续" : "暂停";invoke=>{root.command("pause");}}
                if root.page==5: Button {x:parent.width - 88px;width:88px;caption:"复制";invoke=>{root.command("copy-log");}}
                if root.page==3: Button{x:parent.width - 282px;width:79px;caption:root.which-rule==0 ? "全部" : root.which-rule==1 ? "生效" : "忽略";invoke=>{root.which-rule=mod(root.which-rule+1,3);root.command("rule-filter:"+root.which-rule);}}
                if root.page==3: Field{x:parent.width - 196px;width:78px;prompt:"端口";value<=>root.diag-port;}
                if root.page==1:Button{x:parent.width - 186px;width:68px;caption:"刷新";enabled:root.ready;invoke=>{root.command("refresh-groups");}}
                if root.page==3: Button {x:parent.width - 110px;width:110px;caption:"诊断";enabled:root.ready && root.input!="";invoke=>{root.command("ext:diagnose:"+root.diag-port+":"+root.input);}}
                if root.page==1: Button {x:parent.width - 110px;width:110px;caption:root.sorted ? "恢复顺序" : "延迟排序";invoke=>{root.command("sort");}}
            }
            if root.grid: Flickable {
                x:12px;y:root.list-top;width:parent.width - 24px;height:48px;
                content-height:48px;content-width:max(self.width,root.groups-len*165px);
                for g in root.groups-len: Action{
                    x:g*165px;y:4px;width:157px;height:38px;border-radius:19px;
                    selected:root.entries[g].chosen;enabled:!root.busy;
                    hint:root.entries[g].name+" "+root.entries[g].note;
                    if root.entries[g].flag.width>0: Image {x:10px;width:22px;height:16px;source:root.entries[g].flag;}
                    Label{x:root.entries[g].flag.width>0 ? 39px : 12px;width:parent.width - self.x - 10px;height:100%;text:root.entries[g].name;font-size:14px;}
                    invoke=>{root.command(root.entries[g].action);}
                }
            }
            if root.grid: ListView {
                x:8px;y:root.list-top + 50px;width:parent.width - 16px;height:parent.height - root.list-top - 62px;
                for idx[i] in ceil((root.entries.length - root.groups-len)/root.columns): Rectangle {
                    height:78px;
                    HorizontalLayout {
                        spacing:8px;padding:4px;
                        for col in root.columns: Rectangle {
                            private property<int> pos: root.groups-len + i*root.columns + col;
                            private property<Entry> item:root.entries[self.pos];
                            horizontal-stretch:1;
                            visible:pos<root.entries.length;
                            border-radius:16px;
                            background:Palette.light ? #f2f6fc : #ffffff09;
                            choose := Action {
                                width:parent.width;height:parent.height;border-radius:16px;
                                hint:item.name+" "+item.note;selected:item.chosen;enabled:!root.busy;
                                invoke=>{root.command(item.action);}
                                if item.flag.width>0:Image{x:14px;y:15px;width:22px;height:16px;source:item.flag;}
                                Label{x:item.flag.width>0 ? 44px : 14px;y:10px;height:25px;width:parent.width - self.x - 90px;text:item.name;font-weight:600;}
                                Sub{font-family:"Consolas";color:item.delay<0 ? (Palette.light ? #a82531 : #ff8989) : item.delay==0 ? (Palette.light ? #516481 : #abb6cb) : item.delay<100 ? (Palette.light ? #007553 : #58dfae) : item.delay<=250 ? (Palette.light ? #9a5600 : #ffb95f) : (Palette.light ? #ab3535 : #ff9782);x:14px;y:36px;height:23px;width:parent.width - 105px;text:(item.chosen ? "已选用  ·  " : "")+item.note;}
                            }
                            Button{x:parent.width - 78px;y:16px;width:68px;caption:"测速";enabled:!root.testing && !root.busy;invoke=>{root.command("one:"+item.action);}}
                        }
                    }
                }
            }
            if root.page==2: Rectangle {
                x:18px;y:root.list-top;width:parent.width - 36px;height:parent.height - root.list-top - 12px;
                private property<length> side:root.wide-config ? min(350px,self.width*0.36) : 0px;
                if root.entries.length==0:Sub{x:12px;y:12px;width:parent.width - parent.side - 20px;height:52px;text:"暂无配置 · 粘贴订阅链接或选择本地文件";}
                ListView {
                    x:0px;y:0px;width:parent.width - parent.side;height:parent.height;
                    for data in root.entries: Rectangle {
                        height:116px;
                        Rectangle {
                            x:0px;y:0px;width:parent.width - 12px;height:108px;border-radius:16px;
                            background:data.chosen ? (Palette.light ? #e6f1ff : #203654) : (Palette.light ? #ffffffbd : #ffffff0b);
                            border-width:1px;border-color:data.chosen ? #478ff6 : #8899aa28;
                            Label{x:14px;y:5px;height:26px;width:parent.width - 178px;font-weight:600;text:data.name;}
                            Sub{x:parent.width - 160px;y:5px;height:26px;width:146px;horizontal-alignment:right;text:data.note+(data.chosen ? "   ·   使用中" : "");}
                            Sub{x:14px;y:33px;height:22px;width:parent.width*0.52 - 18px;text:data.online ? (data.quota=="" ? "远程订阅 · 未提供用量" : data.quota) : data.action=="" ? "外部文件 · 编辑另存副本" : "本地配置";}
                            if data.online:Usage{x:parent.width*0.52;y:36px;width:parent.width*0.48 - 14px;value:data.usage;expiry:data.expires;}
                            HorizontalLayout {
                                x:12px;y:63px;height:36px;width:min(parent.width - 24px,570px);spacing:6px;
                                if data.action!="":Button{caption:data.chosen ? "当前" : "切换";primary:!data.chosen;enabled:!root.locked && !data.chosen;invoke=>{root.command("use:"+data.action);}}
                                if data.online:Button{caption:"更新";enabled:!root.locked;invoke=>{root.command("refresh:"+data.action);}}
                                Button{caption:data.online || data.action=="" ? "编辑副本" : "编辑";enabled:!root.locked;invoke=>{root.command(data.action=="" ? "edit" : "card:edit:"+data.action);}}
                                if data.action!="":Button{caption:"重命名";enabled:!root.locked && !root.privacy;hint:root.privacy ? "关闭隐私模式后可查看原名" : "重命名";invoke=>{root.rename-id=data.action;root.input=data.name;root.renaming=true;}}
                                if data.online:Button{caption:data.scheduled ? "定时 6h" : "定时关";enabled:!root.locked;invoke=>{root.command("card:interval:"+data.action);}}
                                if data.action!="":Button{caption:root.delete-id==data.action ? "确认删除" : "删除";enabled:!root.locked && !(root.running && data.chosen);invoke=>{if root.delete-id==data.action {root.command("card:delete:"+data.action);root.delete-id="";}else{root.delete-id=data.action;}}}
                            }
                        }
                    }
                }
                if root.wide-config: Rectangle {
                    x:parent.width - parent.side + 6px;y:0px;width:parent.side - 6px;height:208px;border-radius:16px;background:Palette.light ? #ffffffaa : #ffffff0b;
                    Label{x:18px;y:12px;width:parent.width - 36px;height:32px;font-weight:600;text:"当前配置";}
                    Sub{x:18px;y:50px;width:parent.width - 36px;height:86px;wrap:word-wrap;text:root.summary;}
                    Button{x:16px;y:151px;width:parent.width - 32px;caption:"查看节点  ›";invoke=>{root.go(1);}}
                }
            }
            if !root.grid && root.page!=2: ListView {
                x:8px;y:root.list-top;width:parent.width - 16px;height:parent.height - root.list-top - 12px;
                for entry[i] in root.entries: Rectangle {
                    height:50px;
                    if entry.action=="section":Label{x:10px;y:10px;height:38px;font-weight:600;font-size:14px;color:Palette.light ? #145ab7 : #7abaFF;text:entry.name;}
                    if root.page==7 && entry.action!="section": Rectangle {
                        private property<length> top-round:i>0 && root.entries[i - 1].action=="section" ? 14px : 0px;
                        private property<length> bottom-round:i==root.entries.length - 1 || root.entries[i + 1].action=="section" ? 14px : 0px;
                        border-top-left-radius:top-round;border-top-right-radius:top-round;
                        border-bottom-left-radius:bottom-round;border-bottom-right-radius:bottom-round;
                        height:50px;background:Palette.light ? #ffffff99 : #ffffff08;
                    }
                    if root.page==3:Rectangle{x:2px;y:16px;width:3px;height:18px;border-radius:1.5px;background:entry.note=="未启用" ? #8793a7 : entry.name.starts-with("DOMAIN") ? #409afa : entry.name.starts-with("IP") ? #35bd98 : #ad8bea;}
                    if entry.action!="section": Row {x:0;width:parent.width - (entry.action.starts-with("select:") || entry.action.starts-with("ext:enable:") || entry.action.starts-with("disconnect:") ? 78px : 0px);
                        toggle:root.page==7 && (entry.action=="glass" || entry.action=="privacy" || entry.action=="system-theme" || entry.action=="startup" || entry.action=="auto-update" || entry.action=="kernel-auto" || entry.action=="notice-auto" || entry.action=="ext:login" || entry.action=="ext:silent");
                        delay:entry.delay;flag:entry.flag;name:entry.name;note:entry.note;chosen:entry.chosen;last:i==root.entries.length - 1 || (root.page==7 && root.entries[i + 1].action=="section");
                        enabled:!root.busy && !(root.measuring && entry.action.starts-with("measure:"));invoke=>{root.removing=false;if(entry.action!="" && !entry.action.starts-with("disconnect:")){root.command(entry.action);}}
                    }

                    if entry.action.starts-with("disconnect:"): Button{
                        x:parent.width - 73px;width:68px;caption:"断开";enabled:!root.busy;
                        invoke=>{root.command(entry.action);}
                    }
                    if entry.action.starts-with("ext:enable:"): Button{
                        x:parent.width - 73px;width:68px;caption:"删除…";enabled:!root.busy;
                        invoke=>{root.command("ext:remove:"+entry.action);}
                    }
                    if entry.action.starts-with("select:"): Button{
                        x:parent.width - 73px;width:68px;caption:"测速";enabled:!root.testing;
                        invoke=>{root.command("one:"+entry.action);}
                    }
                }
            }
        }
    }
    if root.pending-page!=-2:Rectangle {
        background:#00000066;
        TouchArea {}
        Rectangle{width:340px;height:150px;border-radius:20px;background:Palette.light ? #ffffff : #202b40;
            Label{x:24px;y:17px;height:30px;text:"放弃未保存的改动？";font-weight:600;}
            Sub{x:24px;y:49px;height:24px;text:"离开后，本次编辑的内容将丢失。";}
            Button{x:22px;y:92px;width:142px;caption:"放弃改动";invoke=>{root.leave(root.pending-page);}}
            Button{x:176px;y:92px;width:142px;primary:true;caption:"继续编辑";invoke=>{root.pending-page=-2;}}
        }
    }
}
}
