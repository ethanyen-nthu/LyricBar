// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore

// MARK: - Browsers

/// The permission prompt blocks for as long as it is on screen, so it gets its own queue.
private let browserPermissionQueue = DispatchQueue(label: "app.lyricbar.browser-permission", qos: .userInitiated)

/// The browsers LyricBar can read a YouTube tab from. All but Safari answer the same
/// AppleScript commands as Chrome.
enum VideoBrowser: String, CaseIterable, Sendable {
    case chrome, brave, edge, vivaldi, arc, safari

    var displayName: String {
        switch self {
        case .chrome: return "Google Chrome"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        case .vivaldi: return "Vivaldi"
        case .arc: return "Arc"
        case .safari: return "Safari"
        }
    }

    var bundleID: String {
        switch self {
        case .chrome: return "com.google.Chrome"
        case .brave: return "com.brave.Browser"
        case .edge: return "com.microsoft.edgemac"
        case .vivaldi: return "com.vivaldi.Vivaldi"
        case .arc: return "company.thebrowser.Browser"
        case .safari: return "com.apple.Safari"
        }
    }

    var isSafari: Bool { self == .safari }

    /// The browser a status line names, by the name it shows.
    static func named(_ name: String) -> VideoBrowser? { allCases.first { $0.displayName == name } }

    /// Where the "Allow JavaScript from Apple Events" switch sits in the menu bar. Safari has
    /// its own two steps, so it has no path here. Edge and Arc are listed under both menus because
    /// the places that describe them disagree.
    var developerMenuPath: String {
        switch self {
        case .chrome, .brave: return tr("View, Developer")
        case .vivaldi: return tr("Tools, Developer")
        case .edge, .arc: return tr("View or Tools, Developer")
        case .safari: return ""
        }
    }

    /// Brings the browser forward, opening it first when it is not running.
    func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Asks macOS whether LyricBar may control this browser. The first time, that shows the
    /// permission prompt and waits for the answer. noErr means allowed, -1743 means it was refused
    /// earlier (the prompt never comes back; the person has to use System Settings), and -600
    /// means the browser is not running.
    func askAutomation() async -> OSStatus {
        let id = bundleID
        return await withCheckedContinuation { (continuation: CheckedContinuation<OSStatus, Never>) in
            browserPermissionQueue.async {
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                continuation.resume(returning: AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true))
            }
        }
    }

    /// Never launches the browser: a script addressed to an app that is not running opens it.
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

// MARK: - What the page says

/// What the JavaScript run in a YouTube tab sends back, as JSON.
struct BrowserVideoState: Decodable, Sendable {
    struct Track: Decodable, Sendable {
        var lc: String?
        var k: String?
    }

    var ok: Bool
    var why: String?
    var music: Bool?
    var id: String?
    var title: String?
    var author: String?
    /// YouTube Music's player bar: the song, and "Artist • Album • Year".
    var mt: String?
    var mb: String?
    /// Seconds into the video, how long it is, and the page's clock when it was read.
    var t: Double?
    var dur: Double?
    var n: Double?
    var paused: Bool?
    /// How fast the video plays now, 1 for normal.
    var r: Double?
    /// A speed the person chose in the player itself while LyricBar's speed was on (0 when none).
    var u: Double?
    var ad: Bool?
    /// Whether the page's player could be asked about the video (false: only the page itself was read).
    var api: Bool?
    /// YouTube's category for the video ("Music", "Education", …).
    var cat: String?
    /// The description of a long video that lists songs with times, for splitting it into songs.
    var desc: String?
    /// Where the page's description was looked for and what was found, for a long video.
    var dd: String?
    /// The description of a video as long as a song, which may have the song's lyrics in it.
    var ld: String?
    /// The music YouTube lists under the description (its songs with their singers), whether the page's
    /// description data was read for this video, and the hashtags in its description.
    struct Shelf: Decodable, Sendable {
        var t: String?
        var a: String?
    }
    var sh: [Shelf]?
    var shk: Bool?
    /// The rows of the music section's credits (Song, Artist, Album, Licenses), one list per song, and
    /// what the page's music section held in a few words, for "Copy Diagnostics".
    struct CreditRow: Decodable, Sendable {
        var l: String?
        var v: String?
    }
    var mr: [[CreditRow]]?
    var mu: String?
    var ht: [String]?
    var tr: [Track]?
    /// The caption download the page was asked to start: its state, and the file once.
    var cs: String?
    var cb: String?
    var cst: Int?
    var ce: String?
    /// A page that is not YouTube: its host name, and what its media session says about the
    /// album and the cover.
    var web: Bool?
    var site: String?
    var album: String?
    var art: String?
}

/// The caption track the monitor wants the page to download.
struct CaptionFetchRequest: Equatable, Sendable {
    var id: String
    var language: String
    var kind: String
}

/// How the captions of a video stand.
enum CaptionOutcome: Equatable, Sendable {
    case pending
    case ready(lrc: String, lineCount: Int)
    /// Not used, and why, for the diagnostics.
    case unavailable(String)
}

/// The video's automatic captions, fetched only to learn when the words were said.
enum AlignmentCaptions: Equatable, Sendable {
    case pending
    case ready(json3: String)
    /// Not available, and why, for the diagnostics.
    case unavailable(String)
}

/// What the person sees in Settings about the YouTube option.
enum BrowserVideoStatus: Equatable {
    case off
    case musicPlaying
    case noBrowser
    case noVideoTab([String])
    case watching(browser: String, title: String)
    /// A video that lists no music and says nothing of music: no lyrics are looked up for it.
    case notASong(browser: String, title: String)
    case needsAutomation(browser: String)
    case needsJavaScript(browser: String)
    case failed(browser: String, message: String)
}

// MARK: - The scripts

enum BrowserVideoScript {
    /// Runs in the YouTube page. Single quotes only and no backslashes, so it can sit inside
    /// an AppleScript string as it is. It returns one line of JSON.
    private static let reader = #"""
    (function(W){
    var drive=function(p,id,lc,k,st){
    var sleep=function(ms){return new Promise(function(r){setTimeout(r,ms);});};
    var poll=async function(f,ms){var end=Date.now()+ms;for(;;){var r=null;try{r=f();}catch(e){}if(r)return r;if(Date.now()>end)return null;await sleep(150);}};
    var isCap=function(a){a=String(a).toLowerCase();return a.indexOf('caption')>=0||a.indexOf('subtitle')>=0;};
    var keep=function(store){var m={};try{for(var i=0;i<store.length;i++){var a=store.key(i);if(isCap(a))m[a]=store.getItem(a);}}catch(e){}return m;};
    var put=function(store,was){try{var gone=[];for(var i=0;i<store.length;i++){var a=store.key(i);if(isCap(a)&&!Object.prototype.hasOwnProperty.call(was,a))gone.push(a);}for(var g=0;g<gone.length;g++){store.removeItem(gone[g]);}for(var b in was){if(Object.prototype.hasOwnProperty.call(was,b)&&store.getItem(b)!==was[b])store.setItem(b,was[b]);}}catch(e){}};
    var same=function(a,b){return !!a&&!!b&&(a.vss_id||'')===(b.vss_id||'')&&(a.languageCode||'')===(b.languageCode||'')&&(a.kind||'')===(b.kind||'');};
    var names=[];
    var find=function(){
    var es=[];
    try{es=performance.getEntriesByType('resource').map(function(e){return e.name;});}catch(e){}
    es=es.concat(names);
    for(var j=es.length-1;j>=0;j--){
    var nm=es[j];
    if(nm.indexOf('/api/timedtext')<0) continue;
    var q='&'+nm.slice(nm.indexOf('?')+1)+'&';
    if(q.indexOf('&v='+id+'&')<0||q.indexOf('&lang='+lc+'&')<0||q.indexOf('&tlang=')>=0) continue;
    if((q.indexOf('&kind=asr&')>=0)!==(k==='asr')) continue;
    return nm;
    }
    return null;
    };
    var saved=null,style=null,obs=null,loaded=false,original=null,chosen=null;
    var restore=async function(){
    if(obs){try{obs.disconnect();}catch(e){}obs=null;}
    if(loaded){loaded=false;try{if(original){if(!same(original,chosen))p.setOption('captions','track',original);}else{p.unloadModule('captions');}}catch(e){}}
    if(saved){await sleep(300);put(localStorage,saved.l);put(sessionStorage,saved.s);saved=null;}
    if(style){try{style.remove();}catch(e){}style=null;}
    };
    return (async function(){
    try{
    var url=find();
    if(!url){
    try{var cur=p.getOption('captions','track');if(cur&&cur.languageCode)original=cur;}catch(e){}
    saved={l:keep(localStorage),s:keep(sessionStorage)};
    style=document.createElement('style');
    style.textContent='.ytp-caption-window-container,.caption-window{display:none!important}';
    document.head.appendChild(style);
    try{obs=new PerformanceObserver(function(l){l.getEntries().forEach(function(e){names.push(e.name);});});obs.observe({entryTypes:['resource']});}catch(e){obs=null;}
    if(original){try{p.unloadModule('captions');}catch(e){}await sleep(150);}
    p.loadModule('captions');
    loaded=true;
    var tl=await poll(function(){var l=p.getOption('captions','tracklist');return l&&l.length?l:null;},4000);
    if(!tl) throw new Error('the player listed no caption tracks');
    var want=null;
    for(var i=0;i<tl.length;i++){if((tl[i].languageCode||'')===lc&&(tl[i].kind||'')===k){want=tl[i];break;}}
    if(!want) throw new Error('the player did not offer that caption track');
    chosen=want;
    p.setOption('captions','track',want);
    url=await poll(find,6000);
    if(!url) throw new Error('the player did not ask for the captions');
    }
    await restore();
    var u=url.replace(/&fmt=[^&]*/,'')+'&fmt=json3';
    var x=await fetch(u,{credentials:'include'});
    var b=await x.text();
    st.s='done';st.body=b;st.status=x.status;
    }catch(e){
    await restore();
    st.s='fail';st.err=String((e&&e.message)||e);
    }
    })();
    };
    try{
    if(location.hostname.indexOf('youtube.com')<0){
    var md=null;try{md=navigator.mediaSession&&navigator.mediaSession.metadata;}catch(e){}
    if(!md||!md.title) return JSON.stringify({ok:false,why:'the page does not say what is playing (no media session)'});
    var ms=[].slice.call(document.querySelectorAll('audio,video')),pick=null;
    for(var q=0;q<ms.length;q++){var e=ms[q];if(!isFinite(e.duration)||!(e.duration>0)||e.duration>14400)continue;
    if(!pick||(pick.paused&&!e.paused)||(pick.paused===e.paused&&e.currentTime>pick.currentTime))pick=e;}
    if(!pick) return JSON.stringify({ok:false,why:'the page has no playing media with a length'});
    var aw='';try{if(md.artwork&&md.artwork.length){aw=md.artwork[md.artwork.length-1].src||'';}}catch(e){}
    return JSON.stringify({ok:true,web:true,site:location.hostname,id:location.hostname,title:String(md.title),author:String(md.artist||''),album:String(md.album||''),art:aw,t:pick.currentTime,dur:pick.duration,n:Date.now(),paused:!!(pick.paused||pick.ended),ad:false});
    }
    var v=document.querySelector('video');
    if(!v||!isFinite(v.duration)||!(v.duration>0)) return JSON.stringify({ok:false,why:'no video loaded'});
    var p=document.getElementById('movie_player');
    var d={};
    try{ if(p&&p.getVideoData) d=p.getVideoData()||{}; }catch(e){}
    var pr=null;
    try{ if(p&&p.getPlayerResponse) pr=p.getPlayerResponse(); }catch(e){}
    var api=!!(p&&p.getVideoData);
    var id=d.video_id||'';
    if(!id){var mv=/[?&]v=([^&#]+)/.exec(location.search||'');if(mv)id=mv[1];}
    var altUsed='none';
    if(!(pr&&pr.videoDetails&&pr.videoDetails.videoId===id)){
    var alts=[
    ['page',function(){return window.ytInitialPlayerResponse;}],
    ['flexy',function(){var f=document.querySelector('ytd-watch-flexy');return f&&(f.playerData||(f.data&&f.data.playerResponse));}],
    ['manager',function(){var m=document.querySelector('ytd-page-manager');var c=m&&m.getCurrentData&&m.getCurrentData();return c&&(c.playerResponse||(c.data&&c.data.playerResponse));}],
    ['ytdplayer',function(){var e=document.querySelector('ytd-player');return e&&e.getPlayerResponse&&e.getPlayerResponse();}],
    ['config',function(){var y=window.ytplayer;var a=y&&y.config&&y.config.args;return (a&&a.raw_player_response)||(y&&y.bootstrapPlayerResponse);}]
    ];
    for(var ai=0;ai<alts.length;ai++){var rr=null;try{rr=alts[ai][1]();}catch(e){}
    if(rr&&rr.videoDetails&&rr.videoDetails.videoId===id){pr=rr;altUsed=alts[ai][0];break;}}
    }
    var ttl=d.title||String(document.title||'').replace(/^[(][0-9]+[)] /,'').replace(/ - YouTube( Music)?$/,'');
    var au=d.author||'';
    if(!au){try{var ae=document.querySelector('ytd-watch-metadata #owner ytd-channel-name a, #owner #channel-name a');if(ae)au=String(ae.textContent||'').trim();}catch(e){}}
    try{(function(){var w=LBSPEED;var ss=NaN;try{ss=parseFloat(sessionStorage.getItem('lbRate'));}catch(e){}
    if(w!==1){var pp=!LBPITCH;var us=window.__lbUser;if(us>0&&Math.abs(us-w)<=0.001){window.__lbUser=0;us=0;}var t=us>0?us:w;window.__lbRate=t;window.__lbKeep=pp;if(Math.abs(v.playbackRate-t)>0.001){v.playbackRate=t;}if(v.preservesPitch!==pp){v.preservesPitch=pp;}v.__lb=1;try{sessionStorage.setItem('lbRate',String(t));}catch(e){}
    if(v.addEventListener&&!v.__lbh){v.__lbh=1;v.__lbm=Date.now();var mark=function(){v.__lbm=Date.now();};var want=function(){var u=window.__lbUser;return u>0?u:window.__lbRate;};var fx=function(){var t2=want();if(t2>0){if(Math.abs(v.playbackRate-t2)>0.001){v.playbackRate=t2;}if(v.preservesPitch!==window.__lbKeep){v.preservesPitch=window.__lbKeep;}}};var rc=function(){var t2=want();if(!(t2>0)){return;}var r=v.playbackRate;if(Math.abs(r-t2)<=0.001){return;}if(Date.now()-(v.__lbm||0)>1500){window.__lbUser=r;}else{v.playbackRate=t2;}};v.addEventListener('loadstart',mark);v.addEventListener('emptied',mark);v.addEventListener('loadedmetadata',function(){mark();fx();});v.addEventListener('playing',fx);v.addEventListener('ratechange',rc);}}
    else{window.__lbRate=0;window.__lbUser=0;if(v.__lb===1||(ss>0&&ss!==1&&Math.abs(v.playbackRate-ss)<0.001)){v.playbackRate=1;v.preservesPitch=true;v.__lb=0;try{sessionStorage.removeItem('lbRate');}catch(e){}}}})();}catch(e){}
    var o={ok:true,api:api,music:location.hostname==='music.youtube.com',id:id,title:ttl,author:au,t:v.currentTime,dur:v.duration,r:v.playbackRate,u:(window.__lbUser>0?window.__lbUser:0),n:Date.now(),paused:!!(v.paused||v.ended),ad:!!(p&&p.classList&&p.classList.contains('ad-showing'))};
    if(o.music){
    var te=document.querySelector('ytmusic-player-bar .title');
    var be=document.querySelector('ytmusic-player-bar .byline');
    o.mt=te?te.textContent.trim():'';
    o.mb=be?be.textContent.trim():'';
    }
    var ct=null,tr=[];
    try{
    var r=pr&&pr.captions&&pr.captions.playerCaptionsTracklistRenderer;
    if(r&&r.captionTracks&&pr.videoDetails&&pr.videoDetails.videoId===id){
    ct=r.captionTracks;
    for(var i=0;i<ct.length;i++){tr.push({lc:ct[i].languageCode||'',k:ct[i].kind||''});}
    var mf=pr.microformat&&pr.microformat.playerMicroformatRenderer;
    o.cat=(mf&&mf.category)||'';
    }
    }catch(e){}
    o.tr=tr;
    var mzTx=function(x){if(!x)return '';if(typeof x==='string')return x;if(x.simpleText!==undefined)return String(x.simpleText);if(x.content!==undefined)return String(x.content);var rs=x.runs;if(!rs)return '';var z='';for(var i=0;i<rs.length;i++){z+=String(rs[i]&&rs[i].text||'');}return z;};
    var mzFind=function(root,want){var out=[];var st=[root];var n=0;while(st.length&&n<30000&&out.length<12){var nd=st.pop();n++;if(!nd||typeof nd!=='object')continue;var hit=nd[want];if(hit&&typeof hit==='object'){out.push(hit);continue;}var ks=Object.keys(nd);for(var q=ks.length-1;q>=0;q--){var cv=nd[ks[q]];if(cv&&typeof cv==='object')st.push(cv);}}return out;};
    var mzRows=function(root){var res=[];var cls=mzFind(root,'carouselLockupRenderer');
    for(var u=0;u<cls.length&&res.length<12;u++){var rows=cls[u]&&cls[u].infoRows;if(!rows)continue;var one=[];
    for(var r=0;r<rows.length&&one.length<8;r++){var ir=rows[r]&&rows[r].infoRowRenderer;if(!ir)continue;var vl=(mzTx(ir.defaultMetadata)||mzTx(ir.expandedMetadata)).trim();if(!vl)continue;one.push({l:mzTx(ir.title).trim().slice(0,30),v:vl.slice(0,150)});}
    if(one.length)res.push(one);}
    return res;};
    var mzCards=function(root){var res=[];var hl=mzFind(root,'horizontalCardListRenderer');
    for(var u=0;u<hl.length;u++){var cs=hl[u]&&hl[u].cards;if(!cs)continue;
    for(var c2=0;c2<cs.length&&res.length<80;c2++){var vm2=cs[c2]&&cs[c2].videoAttributeViewModel;if(!vm2||!vm2.title)continue;var tp2=vm2.onTap&&vm2.onTap.innertubeCommand;if(!(tp2&&tp2.watchEndpoint))continue;res.push({t:String(vm2.title),a:String(vm2.subtitle||'')});}}
    return res;};
    try{(function(){
    if(!o.cat){var mf2=pr&&pr.videoDetails&&pr.videoDetails.videoId===id&&pr.microformat&&pr.microformat.playerMicroformatRenderer;if(mf2&&mf2.category)o.cat=String(mf2.category);}
    if(o.music)return;
    var fl0=document.querySelector('ytd-watch-flexy');var wd0=fl0&&fl0.data;
    var wv0=null;try{wv0=fl0&&fl0.getAttribute('video-id');}catch(x){}
    var we0=wd0&&wd0.currentVideoEndpoint&&wd0.currentVideoEndpoint.watchEndpoint&&wd0.currentVideoEndpoint.watchEndpoint.videoId;
    if(!wd0||!(we0?we0===id:wv0===id))return;
    var sh=[];var panel=false;var ep0=wd0.engagementPanels||[];
    for(var a=0;a<ep0.length;a++){var rr0=ep0[a]&&ep0[a].engagementPanelSectionListRenderer;var it0=rr0&&rr0.content&&rr0.content.structuredDescriptionContentRenderer&&rr0.content.structuredDescriptionContentRenderer.items;if(!it0)continue;panel=true;
    for(var b=0;b<it0.length;b++){var hc=it0[b]&&it0[b].horizontalCardListRenderer;var cs0=hc&&hc.cards;if(!cs0)continue;
    for(var c=0;c<cs0.length&&sh.length<80;c++){var vm=cs0[c]&&cs0[c].videoAttributeViewModel;if(!vm||!vm.title)continue;var tp=vm.onTap&&vm.onTap.innertubeCommand;if(!(tp&&tp.watchEndpoint))continue;sh.push({t:String(vm.title),a:String(vm.subtitle||'')});}}}
    var mzVia='data';
    var mr=[];
    try{mr=mzRows(ep0);}catch(x){}
    var mzDom=0;
    if(!mr.length&&!sh.length){try{var mzEls=document.querySelectorAll('ytd-video-description-music-section-renderer');for(var e1=0;e1<mzEls.length&&e1<4;e1++){var mzD=mzEls[e1]&&mzEls[e1].data;if(mzD){mr=mr.concat(mzRows([mzD]));}}mzDom=mr.length;if(mzDom)mzVia='dom';}catch(x){}}
    if(panel)o.shk=true;
    if(sh.length)o.sh=sh;
    if(mr.length)o.mr=mr;
    o.mu='cards:'+sh.length+' credits:'+mr.length+' panel:'+(panel?1:0)+' via:'+mzVia;
    var tags=[];var addTags=function(t){var m=String(t||'').split(String.fromCharCode(10)).join(' ').split(' ');for(var q=0;q<m.length&&tags.length<20;q++){var w=m[q];if(w.charAt(0)==='#'&&w.length>1&&w.length<=40&&tags.indexOf(w)<0)tags.push(w);}};
    var cn0=(wd0.contents&&wd0.contents.twoColumnWatchNextResults&&wd0.contents.twoColumnWatchNextResults.results&&wd0.contents.twoColumnWatchNextResults.results.results&&wd0.contents.twoColumnWatchNextResults.results.results.contents)||[];
    for(var k=0;k<cn0.length;k++){var pi=cn0[k]&&cn0[k].videoPrimaryInfoRenderer;var stl=pi&&pi.superTitleLink&&pi.superTitleLink.runs;if(stl){for(var g=0;g<stl.length;g++){addTags(stl[g].text);}}
    var si0=cn0[k]&&cn0[k].videoSecondaryInfoRenderer;if(si0&&si0.attributedDescription&&si0.attributedDescription.content)addTags(si0.attributedDescription.content);}
    if(tags.length)o.ht=tags;
    })();}catch(x){}
    try{(function(){
    if(o.music||o.mr||(o.sh&&o.sh.length)||!(v.duration<=900))return;
    var MF=window.__lbMusicFetch=window.__lbMusicFetch||{};var MA=window.__lbMusicAt=window.__lbMusicAt||{};if(!MA[id])MA[id]=Date.now();
    var f3=MF[id];var st='wait';
    if(!f3){
    if(typeof fetch==='function'&&Date.now()-MA[id]>2500){var fm={s:'loading'};MF[id]=fm;st='loading';
    try{fetch('/watch?v='+encodeURIComponent(id),{credentials:'same-origin'}).then(function(r){return r.text();}).then(function(h){
    var Q2=String.fromCharCode(34);var a0=h.indexOf('ytInitialData = ');var a1=a0<0?h.indexOf('ytInitialData'+Q2+'] = '):a0;var a2=a1<0?-1:h.indexOf('{',a1);
    if(a2<0){fm.s='fail';fm.why='no page data';return;}
    var b2=h.indexOf(';</script>',a2);if(b2<0){fm.s='fail';fm.why='no end';return;}
    var dj=JSON.parse(h.slice(a2,b2));var pn=dj&&dj.engagementPanels;
    try{var Q3=Q2+'shortDescription'+Q2+':'+Q2;var a3=h.indexOf(Q2+'videoId'+Q2+':'+Q2+id+Q2);var k3=a3<0?-1:h.indexOf(Q3,a3);if(k3>=0){var j3=k3+Q3.length,e3=j3;while(e3<h.length){var c3=h.charCodeAt(e3);if(c3===92){e3+=2;continue;}if(c3===34)break;e3++;}fm.t=JSON.parse(Q2+h.slice(j3,e3)+Q2);}}catch(x){}
    fm.mr=pn?mzRows(pn):[];fm.sh=pn?mzCards(pn):[];fm.s='done';}).catch(function(){fm.s='fail';fm.why='error';});}catch(x){fm.s='fail';}}
    }else if(f3.s==='done'){
    if(f3.mr&&f3.mr.length)o.mr=f3.mr;if(f3.sh&&f3.sh.length)o.sh=f3.sh;st='done '+((f3.mr&&f3.mr.length)||0)+'+'+((f3.sh&&f3.sh.length)||0);
    }else{st=f3.s+(f3.why?' '+f3.why:'');}
    o.mu=(o.mu||'no page data')+' fetch:'+st;
    })();}catch(x){}
    var dd='';
    if(!o.music&&v.duration>=600){
    try{
    var cands=[];
    var kinds=[];var want=function(k,t){t=t?String(t):'';dd+=' '+k+':'+t.length;if(t){cands.push(t);kinds.push(k);}};
    var fromResp=function(r){return r&&r.videoDetails&&r.videoDetails.videoId===id?(r.videoDetails.shortDescription||''):'';};
    var get=function(k,f){var t='';try{t=f();}catch(e){}want(k,t);};
    var ytdp=null;try{ytdp=document.querySelector('ytd-player');}catch(e){}
    dd='p:'+(p?1:0)+' gpr:'+(p?typeof p.getPlayerResponse:'-')+' ytd:'+(ytdp?typeof ytdp.getPlayerResponse:'-')+' ytplayer:'+typeof window.ytplayer+' alt:'+altUsed;
    get('player',function(){return fromResp(pr);});
    get('page',function(){return fromResp(window.ytInitialPlayerResponse);});
    var fl=null;try{fl=document.querySelector('ytd-watch-flexy');}catch(e){}
    get('flexy',function(){return fromResp(fl&&(fl.playerData||(fl.data&&fl.data.playerResponse)));});
    get('manager',function(){var pm=document.querySelector('ytd-page-manager');var cd=pm&&pm.getCurrentData&&pm.getCurrentData();return fromResp(cd&&(cd.playerResponse||(cd.data&&cd.data.playerResponse)));});
    var wid=null;try{wid=fl&&fl.getAttribute('video-id');}catch(e){}
    var wd=null;try{wd=fl&&fl.data;}catch(e){}
    var wdId=null;try{wdId=wd&&wd.currentVideoEndpoint&&wd.currentVideoEndpoint.watchEndpoint&&wd.currentVideoEndpoint.watchEndpoint.videoId;}catch(e){}
    var wdOk=!!wd&&(wdId?wdId===id:wid===id);
    get('next',function(){if(!wdOk)return '';var best='';var c=wd.contents.twoColumnWatchNextResults.results.results.contents||[];
    for(var i=0;i<c.length;i++){var si=c[i]&&c[i].videoSecondaryInfoRenderer;if(!si)continue;var t='';
    if(si.attributedDescription&&si.attributedDescription.content){t=String(si.attributedDescription.content);}
    else if(si.description&&si.description.runs){for(var r=0;r<si.description.runs.length;r++){t+=String(si.description.runs[r].text||'');}}
    else if(si.description&&si.description.simpleText){t=String(si.description.simpleText);}
    if(t.length>best.length)best=t;}
    return best;});
    get('panel',function(){if(!wdOk)return '';var best='';var ep=wd.engagementPanels||[];
    for(var i=0;i<ep.length;i++){var r=ep[i]&&ep[i].engagementPanelSectionListRenderer;var it=r&&r.content&&r.content.structuredDescriptionContentRenderer&&r.content.structuredDescriptionContentRenderer.items;if(!it)continue;
    for(var k=0;k<it.length;k++){var b=it[k]&&it[k].expandableVideoDescriptionBodyRenderer;var t=b&&b.attributedDescriptionBodyText&&b.attributedDescriptionBodyText.content;if(t&&String(t).length>best.length)best=String(t);}}
    return best;});
    get('chapters',function(){if(!wdOk)return '';var po=wd.playerOverlays&&wd.playerOverlays.playerOverlayRenderer;var d1=po&&po.decoratedPlayerBarRenderer;var d2=d1&&(d1.decoratedPlayerBarRenderer||d1);var mm=d2&&d2.playerBar&&d2.playerBar.multiMarkersPlayerBarRenderer;var ms=(mm&&mm.markersMap)||[];var best='',bn=0;
    for(var i=0;i<ms.length;i++){if(String(ms[i]&&ms[i].key||'').indexOf('CHAPTERS')<0)continue;var cs=(ms[i].value&&ms[i].value.chapters)||[];if(cs.length<=bn)continue;var t='';
    for(var k=0;k<cs.length;k++){var cr=cs[k]&&cs[k].chapterRenderer;if(!cr)continue;var sec=Math.floor((Number(cr.timeRangeStartMillis)||0)/1000);var nm=mzTx(cr.title);if(!nm)continue;t+=Math.floor(sec/60)+':'+(sec%60<10?'0':'')+(sec%60)+' '+nm+String.fromCharCode(10);}
    if(t){best=t;bn=cs.length;}}
    return best;});
    var F=window.__lbDescFetch=window.__lbDescFetch||{};
    get('fetched',function(){var f=F[id];return f&&f.s==='done'?f.t:'';});
    var SEEN=window.__lbSeen=window.__lbSeen||{};if(!SEEN[id])SEEN[id]=Date.now();
    get('comment',function(){var th=document.querySelectorAll('ytd-comment-thread-renderer #content-text, ytd-comment-view-model #content-text');dd+=' comments:'+th.length;if(Date.now()-SEEN[id]<4000)return '';var best='',bn=2;for(var i2=0;i2<th.length&&i2<40;i2++){var t2=String(th[i2].textContent||'');var m2=t2.match(/[0-9]+:[0-5][0-9]/g);var n2=m2?m2.length:0;if(n2>bn){bn=n2;best=t2;}}return best;});
    if(!wid||wid===id){
    get('text',function(){var de=document.querySelector('#description-inline-expander')||document.querySelector('ytd-watch-metadata #description')||document.querySelector('#description-inner');if(!de)return '';var a=String(de.textContent||''),b=String(de.innerText||'');return a.length>b.length?a:b;});
    }else{dd+=' text:other video';}
    var sd='',hits=-1,sk='';
    for(var ci=0;ci<cands.length;ci++){var m=cands[ci].match(/[0-9]+:[0-5][0-9]/g);var n=m?m.length:0;var kc=kinds[ci];
    var better=n>hits||(n===hits&&((sk==='text'&&kc!=='text')||((sk==='text')===(kc==='text')&&cands[ci].length>sd.length)));
    if(better){sd=cands[ci];hits=n;sk=kc;}}
    dd+=' times:'+(hits>0?hits:0)+(sk?' used:'+sk:'');
    try{
    if(LBCOMMENTS&&hits<1){
    var SC=window.__lbScr=window.__lbScr||{};
    if(!SC[id]&&Date.now()-SEEN[id]>3000&&(window.scrollY||0)<150&&!document.fullscreenElement){
    var ce=document.querySelector('ytd-comments');
    if(ce&&document.querySelectorAll('ytd-comment-thread-renderer').length<1){
    SC[id]=1;var y0=window.scrollY||0;var moved=false;
    var mv=function(){moved=true;};
    window.addEventListener('wheel',mv,true);window.addEventListener('keydown',mv,true);window.addEventListener('touchstart',mv,true);
    window.scrollTo(0,Math.max(0,ce.getBoundingClientRect().top+y0-60));
    var tries=0;
    var iv=setInterval(function(){tries++;var n=document.querySelectorAll('ytd-comment-thread-renderer').length;
    if(n>0||tries>24){clearInterval(iv);window.removeEventListener('wheel',mv,true);window.removeEventListener('keydown',mv,true);window.removeEventListener('touchstart',mv,true);if(!moved){window.scrollTo(0,y0);}}},250);
    dd+=' scrolled:1';}}}
    }catch(e5){}
    if(sk==='text'||!sk){
    if(id&&!F[id]&&typeof fetch==='function'){var fs={s:'loading'};F[id]=fs;
    try{fetch('/watch?v='+encodeURIComponent(id),{credentials:'same-origin'}).then(function(r){return r.text();}).then(function(h){
    var Q=String.fromCharCode(34);var at=h.indexOf(Q+'videoId'+Q+':'+Q+id+Q);var kk=at<0?-1:h.indexOf(Q+'shortDescription'+Q+':'+Q,at);
    if(kk<0){fs.s='fail';return;}
    var j=kk+20,e=j;while(e<h.length){var ch=h.charCodeAt(e);if(ch===92){e+=2;continue;}if(ch===34)break;e++;}
    fs.t=JSON.parse(Q+h.slice(j,e)+Q);fs.s='done';}).catch(function(){fs.s='fail';});}catch(e){fs.s='fail';}}
    }
    if(sd){var D=window.__lbDesc=window.__lbDesc||{};var dst=D[id]||(D[id]={n:0,len:-1});dst.n++;if(dst.n<=8||sd.length!==dst.len||dst.n%30===0){o.desc=sd.slice(0,9000);}dst.len=sd.length;}
    }catch(e){dd='error '+String(e);}
    o.dd=dd.trim();
    }
    if(!o.music&&v.duration>=60&&v.duration<600){try{
    var LD=window.__lbLyr=window.__lbLyr||{};var ld=LD[id]||(LD[id]={n:0,len:0});
    if(ld.n<40){ld.n++;var fr=function(r){return r&&r.videoDetails&&r.videoDetails.videoId===id?String(r.videoDetails.shortDescription||''):'';};
    var lt=fr(pr)||fr(window.ytInitialPlayerResponse);
    if(!lt){var mf=window.__lbMusicFetch&&window.__lbMusicFetch[id];if(mf&&mf.t)lt=mf.t;}
    if(lt.length>200&&lt.length!==ld.len){ld.len=lt.length;ld.k=0;}
    if(lt.length>200&&ld.k<3){ld.k++;o.ld=lt.slice(0,9000);}}
    }catch(e){}}
    var C=window.__lbCap=window.__lbCap||{};
    if(W&&W.id===id&&C[id]&&C[id].taken){delete C[id];}
    if(W&&W.id===id&&ct&&!C[id]&&!o.ad){
    var t=null;
    for(var j=0;j<ct.length;j++){if((ct[j].languageCode||'')===W.lc&&(ct[j].kind||'')===W.k){t=ct[j];break;}}
    if(t&&p){
    var st={s:'loading',at:Date.now()};
    C[id]=st;
    drive(p,id,W.lc,W.k,st);
    }else{C[id]={s:'fail',err:'track not found'};}
    }
    var c=C[id];
    if(c&&c.s==='loading'&&Date.now()-c.at>40000){c.s='fail';c.err='timed out in the page';}
    if(c){o.cs=c.s;if(c.s==='done'&&!c.taken){c.taken=true;o.cb=c.body;o.cst=c.status;}if(c.s==='fail')o.ce=c.err;}
    return JSON.stringify(o);
    }catch(e){return JSON.stringify({ok:false,why:String(e)});}
    })(WANT)
    """#

    /// Only letters, digits, dash and underscore reach the script.
    private static func safe(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(40))
    }

    /// Whether a long video that shows no song list may have its page scrolled to the comments and
    /// back, once, so YouTube loads them (a pinned comment often lists the songs). The Settings switch.
    static var readComments = true

    /// How fast videos are made to play (1: left alone), and whether the pitch follows the speed
    /// (a record slowed down) or stays where it is. The Sound page sets them.
    static var speed = 1.0
    static var speedFollowsPitch = true
    /// Whether a script that changes a video's speed was ever sent, so that switching LyricBar's reading off
    /// (or quitting) knows the pages may still be playing at the speed it chose.
    static var speedSent = false

    /// Puts a page back to normal speed if LyricBar set the speed: on the video it changed, or on one made
    /// since (YouTube carries the speed over to the next video element and across a reload; the tab
    /// remembers what LyricBar chose). A speed the person chose themselves is left alone.
    static let restoreJS: String = """
    (function(){try{window.__lbRate=0;window.__lbUser=0;var v=document.querySelector('video');if(!v)return 'none';
    var ss=NaN;try{ss=parseFloat(sessionStorage.getItem('lbRate'));}catch(e){}
    if(v.__lb===1||(ss>0&&ss!==1&&Math.abs(v.playbackRate-ss)<0.001)){v.playbackRate=1;v.preservesPitch=true;v.__lb=0;try{sessionStorage.removeItem('lbRate');}catch(e){}return 'reset';}
    return 'ok';}catch(e){return 'err';}})();
    """
    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")

    static func readerJS(fetch: CaptionFetchRequest?) -> String {
        if speed != 1 { speedSent = true }
        let want = fetch.map { "{id:'\(safe($0.id))',lc:'\(safe($0.language))',k:'\(safe($0.kind))'}" } ?? "null"
        return reader
            .replacingOccurrences(of: "LBCOMMENTS", with: readComments ? "true" : "false")
            .replacingOccurrences(of: "LBSPEED", with: String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), speed.isFinite ? min(max(speed, 0.25), 2) : 1))
            .replacingOccurrences(of: "LBPITCH", with: speedFollowsPitch ? "true" : "false")
            .replacingOccurrences(of: "WANT", with: want)
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
    }

    private static func run(_ browser: VideoBrowser, js: String, in tab: String) -> String {
        browser.isSafari
            ? "do JavaScript \"\(js)\" in \(tab)"
            : "execute \(tab) javascript \"\(js)\""
    }

    /// Looks through every tab of the browser and runs `js` in each one on YouTube. Each answer
    /// comes back as "window|tab|reply", or "window|tab|ERR number: message".
    static func scan(_ browser: VideoBrowser, js: String, sites web: Bool = true, extraSites: [String] = []) -> String {
        let sites = (web ? WebPlayerSites.addressPieces(extra: extraSites) : [])
            .map { "or ((lbURL as text) contains \"\($0)\")" }
            .joined(separator: " ")
        return """
        tell application id "\(browser.bundleID)"
            with timeout of 6 seconds
                set lbOut to {}
                set lbTotal to 0
                repeat with lbW from 1 to (count of windows)
                    set lbURLs to {}
                    try
                        set lbURLs to URL of every tab of window lbW
                    end try
                    if class of lbURLs is not list then set lbURLs to {lbURLs}
                    set lbTotal to lbTotal + (count of lbURLs)
                    repeat with lbT from 1 to (count of lbURLs)
                        set lbURL to item lbT of lbURLs
                        if lbURL is not missing value then
                            if ((lbURL as text) contains "youtube.com/watch") or ((lbURL as text) contains "music.youtube.com") \(sites) then
                                try
                                    set lbReply to \(run(browser, js: js, in: "(tab lbT of window lbW)"))
                                    set end of lbOut to ((lbW as string) & "|" & (lbT as string) & "|" & lbReply)
                                on error lbMsg number lbNum
                                    set end of lbOut to ((lbW as string) & "|" & (lbT as string) & "|ERR " & (lbNum as string) & ": " & lbMsg)
                                end try
                            end if
                        end if
                    end repeat
                end repeat
                set end of lbOut to ("0|0|META " & ((count of windows) as string) & " windows, " & (lbTotal as string) & " tabs")
                return lbOut
            end timeout
        end tell
        """
    }

    /// Runs `js` in one tab.
    static func tab(_ browser: VideoBrowser, window: Int, tab: Int, js: String) -> String {
        """
        tell application id "\(browser.bundleID)"
            with timeout of 5 seconds
                \(run(browser, js: js, in: "(tab \(tab) of window \(window))"))
            end timeout
        end tell
        """
    }
}

// MARK: - Scanning (off the main thread)

/// One script at a time in the whole app: run side by side, AppleScript mixes them up, and Spotify's question was
/// answered with "Google Chrome got an error: Can't get current track".
private let browserQueue = DispatchQueue(label: "app.lyricbar.browser", qos: .userInitiated, target: scriptQueue)

private struct TabReading: Sendable {
    var browser: VideoBrowser
    var window: Int
    var tab: Int
    var state: BrowserVideoState
    /// ProcessInfo.systemUptime at the moment the page read the playback time.
    var sampledAt: TimeInterval
}

private enum BrowserProblem: Sendable, Equatable {
    case automationDenied(VideoBrowser)
    case javascriptOff(VideoBrowser)
    case other(VideoBrowser, String)
}

private struct BrowserScan: Sendable {
    var readings: [TabReading] = []
    var problems: [BrowserProblem] = []
    var checked: [VideoBrowser] = []
    var seconds: TimeInterval = 0
    var undecodable: String?
    /// What each browser said about how many windows and tabs it has.
    var notes: [String] = []
}

private func classify(_ message: String, number: Int, browser: VideoBrowser) -> BrowserProblem {
    let lower = message.lowercased()
    if number == -1743 { return .automationDenied(browser) }
    if lower.contains("javascript"), lower.contains("apple events") || lower.contains("applescript") {
        return .javascriptOff(browser)
    }
    return .other(browser, "\(number): \(message)")
}

/// The question asked every second, one for each browser: making it ready takes longer than asking. Only touched on `browserQueue`.
private var keptScans: [VideoBrowser: (source: String, script: NSAppleScript)] = [:]

private func scanBlocking(_ browsers: [VideoBrowser], fetch: CaptionFetchRequest?, web: Bool, extraSites: [String]) -> BrowserScan {
    var result = BrowserScan()
    let started = ProcessInfo.processInfo.systemUptime
    let js = BrowserVideoScript.readerJS(fetch: fetch)
    for browser in browsers {
        result.checked.append(browser)
        let source = BrowserVideoScript.scan(browser, js: js, sites: web, extraSites: extraSites)
        guard let script = keptScans[browser].flatMap({ $0.source == source ? $0.script : nil }) ?? NSAppleScript(source: source) else {
            result.problems.append(.other(browser, "the script could not be created"))
            continue
        }
        var error: NSDictionary?
        let desc = script.executeAndReturnError(&error)
        // One that failed is made anew: the browser may have been closed and opened since.
        keptScans[browser] = error == nil ? (source, script) : nil
        if let error {
            let code = (error["NSAppleScriptErrorNumber"] as? Int) ?? 0
            let message = (error["NSAppleScriptErrorMessage"] as? String) ?? "unknown error"
            if code == -600 { continue }     // it quit while we were asking
            result.problems.append(classify(message, number: code, browser: browser))
            continue
        }
        let count = desc.numberOfItems
        guard count > 0 else { continue }
        for index in 1...count {
            guard let line = desc.atIndex(index)?.stringValue else { continue }
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let window = Int(parts[0]), let tab = Int(parts[1]) else { continue }
            let payload = String(parts[2])
            if window == 0, tab == 0 {
                result.notes.append("\(browser.displayName) has \(payload.dropFirst(5))")
                continue
            }
            if payload.hasPrefix("ERR ") {
                let body = payload.dropFirst(4)
                let pieces = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                let number = Int(pieces.first ?? "") ?? 0
                let message = pieces.count > 1 ? String(pieces[1]).trimmingCharacters(in: .whitespaces) : String(body)
                result.problems.append(classify(message, number: number, browser: browser))
                continue
            }
            guard let data = payload.data(using: .utf8),
                  let state = try? JSONDecoder().decode(BrowserVideoState.self, from: data) else {
                result.undecodable = String(payload.prefix(120))
                continue
            }
            // The page's own clock says when it read the time, which is more exact than when
            // the answer got here.
            let now = ProcessInfo.processInfo.systemUptime
            var age = 0.0
            if let stamp = state.n {
                age = min(5, max(0, Date().timeIntervalSince1970 - stamp / 1000))
            }
            result.readings.append(TabReading(browser: browser, window: window, tab: tab, state: state, sampledAt: now - age))
        }
    }
    result.seconds = ProcessInfo.processInfo.systemUptime - started
    return result
}

private func scan(_ browsers: [VideoBrowser], fetch: CaptionFetchRequest?, web: Bool, extraSites: [String]) async -> BrowserScan {
    await withCheckedContinuation { (continuation: CheckedContinuation<BrowserScan, Never>) in
        browserQueue.async { continuation.resume(returning: scanBlocking(browsers, fetch: fetch, web: web, extraSites: extraSites)) }
    }
}

private func runInTab(_ browser: VideoBrowser, window: Int, tab: Int, js: String) {
    browserQueue.async {
        guard let script = NSAppleScript(source: BrowserVideoScript.tab(browser, window: window, tab: tab, js: js)) else { return }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
    }
}

// MARK: - Monitor

/// Follows a YouTube or YouTube Music tab in the browser, as a second source of playback next
/// to Spotify and Apple Music. Off unless the person turns it on in Settings, and quiet while
/// a music app is playing.
@MainActor
final class BrowserVideoMonitor: ObservableObject {
    @Published private(set) var snapshot: PlaybackSnapshot?
    @Published private(set) var status: BrowserVideoStatus = .off

    /// Called with the speed the person picked in the player's own menu (or with its keys) while LyricBar's
    /// speed was on, so LyricBar's setting follows it and the two stop pulling against each other.
    var onSpeedChosen: ((Double) -> Void)?

    private func noteChosenSpeed(_ state: BrowserVideoState) {
        guard let chosen = state.u, chosen >= 0.25, chosen <= 4 else { return }
        onSpeedChosen?(chosen)
    }

    /// Asked every tick: true while Spotify or Apple Music is playing, which the browser then
    /// is not read for.
    var musicIsPlaying: () -> Bool = { false }

    private(set) var enabled = false
    private(set) var useCaptions = true
    /// Other music sites (Amazon Music, TIDAL, Deezer and so on) are read as well as YouTube.
    private(set) var useWebPlayers = true
    private var extraSites: [String] = []

    private var timer: Timer?
    private var inFlight = false
    private var inFlightSince: TimeInterval = 0
    private var nextScanAt: TimeInterval = 0
    /// A video must look the same on two reads in a row before it is shown, because the page
    /// can name the new video a moment before it changes the title.
    private var candidate: (key: String, count: Int)?
    private var lastTab: (browser: VideoBrowser, window: Int, tab: Int)?
    private var outcomes: [String: CaptionOutcome] = [:]
    private var outcomeOrder: [String] = []
    private var pendingSince: [String: TimeInterval] = [:]
    /// The automatic captions fetched to line the lyrics up, and the caption tracks each video offered.
    private var alignments: [String: AlignmentCaptions] = [:]
    private var alignmentOrder: [String] = []
    private var alignmentSince: [String: TimeInterval] = [:]
    private var alignmentWanted = Set<String>()
    private var alignmentWantedSince: [String: TimeInterval] = [:]
    /// Videos whose written captions never finished downloading: the page's state for them is stuck.
    private var pageCaptionsStuck = Set<String>()
    private var tracksSeen: [String: [BrowserVideoState.Track]] = [:]
    /// The title and channel of each video whose captions were asked for, to tell a translation from the words sung.
    private var songTexts: [String: String] = [:]
    private(set) var useAlignment = true
    /// A video that says nothing of music is not looked up for lyrics.
    private(set) var songsOnly = true
    private var shelfJudged: [String: Int] = [:]
    /// What the page's music section held for each video, for "Copy Diagnostics".
    private var musicNotes: [String: String] = [:]
    private var lastMusicID: String?
    private var fetchRequest: CaptionFetchRequest?
    private var lastProblem: String?
    private var lastScanSeconds: TimeInterval = 0
    private var lastVideo = "none"
    /// What the video in front is called and who uploaded it, as the page says, so a lookup that
    /// cannot read the title as a song and an artist can read it again.
    private var lastText: (id: String, text: YouTubeTitle.VideoText)?
    /// The songs inside a long video, by video id, read once from its description (empty: no list).
    private var trackLists: [String: [TrackList.Entry]] = [:]
    /// The descriptions of the last videos that are as long as a song, by video id.
    private var shortDescriptions: [String: String] = [:]
    /// What is written under a video, when it is as long as a song.
    func descriptionText(for id: String) -> String? { shortDescriptions[id] }
    /// What the page said about a long video's description, for "Copy Diagnostics".
    private var descriptionNotes: [String: String] = [:]
    /// The videos whose description the page has sent at least once.
    private var descriptionSent: Set<String> = []
    private var lastLongID: String?
    private var estimating = Set<String>()
    /// The same songs read as a title and a singer each, with the whole list in view.
    private var songReadings: [String: (reading: SongListReader.Reading, title: String)] = [:]
    /// Set by the lyrics controller: asks the lyric database what a list leaves open.
    var listSettler: ((_ reading: SongListReader.Reading, _ title: String, _ channel: String) async -> SongListReader.Reading)?

    /// A song of a long video as its list names it, for the lookup.
    func listedSong(for trackID: String) -> (song: ListedSong, line: String, videoTitle: String)? {
        let parts = trackID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "ytchapter", let index = Int(parts[2]), let list = trackLists[String(parts[1])], list.indices.contains(index),
              let known = songReadings[String(parts[1])], known.reading.songs.indices.contains(index) else { return nil }
        return (known.reading.songs[index], list[index].text, known.title)
    }

    /// Reads the list as a whole, now and again with the database's help, before its first song is shown.
    private func readSongs(of list: [TrackList.Entry], id: String, title: String, channel: String) {
        let first = SongListReader.read(list.map(\.text), videoTitle: title, channel: channel)
        songReadings[id] = (first, title)
        if songReadings.count > 20, let old = songReadings.keys.first(where: { $0 != id }) { songReadings[old] = nil }
        guard let listSettler, !list.isEmpty else { return }
        settling.insert(id)
        Task { [weak self] in
            // A slow answer must not keep the songs waiting.
            let settled = await withTaskGroup(of: SongListReader.Reading?.self) { group in
                group.addTask { await listSettler(first, title, channel) }
                group.addTask { try? await Task.sleep(nanoseconds: 12_000_000_000); return nil }
                let answer = await group.next() ?? nil
                group.cancelAll()
                return answer
            }
            guard let self else { return }
            self.settling.remove(id)
            guard let settled, settled != first else { return }
            self.songReadings[id] = (settled, title)
            EventLog.shared.note("YouTube: the list of video \(id) was read again with the lyric database's help, as \(settled.songs.prefix(2).map { "\"\($0.title)\" by \"\($0.artist)\"" }.joined(separator: ", "))")
        }
    }
    private var settling = Set<String>()
    /// The description last judged for each long video, so "no list" is looked at again when a different one arrives.
    private var descriptionJudged: [String: String] = [:]
    /// Set by the lyrics controller: guesses where each song of a list without times starts.
    var songEstimator: ((_ names: [String], _ title: String, _ duration: Double) async -> (entries: [TrackList.Entry]?, note: String))?
    /// Where the song now showing starts in its video. Zero for a video that is one song.
    private var songStart: Double = 0
    private var useAutoLyrics = true
    private var scans = 0
    /// The self-test and the screenshots show one fixed status instead of reading a browser.
    private var pinnedStatus: BrowserVideoStatus?

    func configure(enabled newEnabled: Bool, captions: Bool, aligning: Bool = true, webPlayers: Bool = true, extraSites extra: [String] = [], songsOnly only: Bool = true, autoLyrics: Bool = true) {
        useAutoLyrics = autoLyrics
        useCaptions = captions
        songsOnly = only
        useAlignment = aligning
        useWebPlayers = webPlayers
        extraSites = extra
        guard newEnabled != enabled else { return }
        enabled = newEnabled
        if enabled {
            EventLog.shared.note("YouTube in the browser: switched on")
            let t = Timer(timeInterval: 1.0, target: self, selector: #selector(tickFired), userInfo: nil, repeats: true)
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            timer = t
            nextScanAt = 0
            tick()
        } else {
            EventLog.shared.note("YouTube in the browser: switched off")
            timer?.invalidate()
            timer = nil
            reset()
            status = .off
            restoreSpeed()
        }
    }

    @objc private func tickFired() { tick() }

    /// Puts every YouTube tab back to normal speed if LyricBar had changed it. Reading the tabs is
    /// what takes the speed off again when the person switches it off, so this is for when that
    /// reading stops (LyricBar switched off, or quitting): without it a tab would stay slowed down.
    /// With `wait`, holds on for up to that many seconds for the browsers to answer.
    func restoreSpeed(wait: TimeInterval = 0) {
        guard BrowserVideoScript.speedSent else { return }
        BrowserVideoScript.speedSent = false
        let browsers = VideoBrowser.allCases.filter(\.isRunning)
        guard !browsers.isEmpty else { return }
        let web = useWebPlayers
        let extra = extraSites
        let finished = DispatchSemaphore(value: 0)
        browserQueue.async {
            for browser in browsers {
                guard let script = NSAppleScript(source: BrowserVideoScript.scan(browser, js: BrowserVideoScript.restoreJS, sites: web, extraSites: extra)) else { continue }
                var error: NSDictionary?
                script.executeAndReturnError(&error)
            }
            finished.signal()
        }
        if wait > 0 { _ = finished.wait(timeout: .now() + wait) }
    }

    /// Looks at the tab now, without waiting for the next tick.
    func refreshNow() {
        nextScanAt = 0
        tick()
    }

    private func reset() {
        if snapshot != nil { snapshot = nil }
        candidate = nil
        lastTab = nil
        fetchRequest = nil
        inFlight = false
    }

    private func tick() {
        guard enabled, pinnedStatus == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if musicIsPlaying() {
            reset()
            if status != .musicPlaying { status = .musicPlaying }
            return
        }
        if inFlight {
            guard now - inFlightSince > 12 else { return }
            inFlight = false       // a scan that never came back must not stop the next
        }
        guard now >= nextScanAt else { return }
        let running = VideoBrowser.allCases.filter(\.isRunning)
        guard !running.isEmpty else {
            if snapshot != nil { snapshot = nil }
            candidate = nil
            status = .noBrowser
            nextScanAt = now + 2
            return
        }
        // The browser a video was last found in goes first.
        let order = running.sorted { a, _ in a == lastTab?.browser }
        inFlight = true
        inFlightSince = now
        let fetch = fetchRequest
        let web = useWebPlayers
        let extra = extraSites
        Task { [weak self] in
            let result = await scan(order, fetch: fetch, web: web, extraSites: extra)
            self?.finish(result)
        }
    }

    // MARK: Reading

    private func finish(_ scan: BrowserScan) {
        inFlight = false
        guard enabled, pinnedStatus == nil else { return }
        scans += 1
        lastScanSeconds = scan.seconds
        let now = ProcessInfo.processInfo.systemUptime
        let videos = scan.readings.filter { $0.state.ok && !($0.state.id ?? "").isEmpty }

        guard !videos.isEmpty else {
            if snapshot != nil { snapshot = nil }
            candidate = nil
            lastTab = nil
            nextScanAt = now + 2
            if let problem = scan.problems.first {
                status = Self.status(for: problem)
                lastProblem = Self.describe(problem)
            } else {
                let why = scan.readings.compactMap { $0.state.ok ? nil : $0.state.why }.first
                let tabs = scan.notes.isEmpty ? "" : " (" + scan.notes.joined(separator: "; ") + ")"
                if let odd = scan.undecodable {
                    lastProblem = "the page answered with something unexpected: \(odd)\(tabs)"
                } else if let why {
                    lastProblem = "a YouTube tab is open but has no video: \(why)\(tabs)"
                } else if let first = scan.readings.first {
                    let title = String((first.state.title ?? "").prefix(40))
                    let reachable = first.state.api == true ? "yes" : "no"
                    lastProblem = "\(scan.readings.count) YouTube tab(s) answered but none had a video id (player reachable: \(reachable), title: \(title))\(tabs)"
                } else {
                    lastProblem = "no tab with a YouTube video address was found\(tabs)"
                }
                status = .noVideoTab(scan.checked.map(\.displayName))
            }
            return
        }
        nextScanAt = 0
        lastProblem = nil

        // Whatever is playing; otherwise the tab that was being followed; otherwise the first.
        let playing = videos.filter { $0.state.paused != true && $0.state.ad != true }
        let followed = videos.first { reading in
            guard let tab = lastTab else { return false }
            return reading.browser == tab.browser && reading.window == tab.window && reading.tab == tab.tab
        }
        let stillPlaying = playing.first { reading in
            guard let tab = lastTab else { return false }
            return reading.browser == tab.browser && reading.window == tab.window && reading.tab == tab.tab
        }
        let chosen = stillPlaying ?? playing.first ?? followed ?? videos[0]
        lastTab = (chosen.browser, chosen.window, chosen.tab)
        show(chosen, now: now)
    }

    private func show(_ reading: TabReading, now: TimeInterval) {
        let s = reading.state
        guard let id = s.id, let position = s.t, let duration = s.dur else { return }
        if s.web == true {
            showWebPlayer(reading, site: s.site ?? id, position: position, duration: duration)
            return
        }
        let trackID = "youtube:" + id

        // An advertisement is not the song: keep the song where it was and stop its clock.
        if s.ad == true {
            if var current = snapshot {
                current.position = current.position(at: now)
                current.sampledAt = now
                current.isPlaying = false
                snapshot = current
            }
            return
        }

        if let text = s.ld {
            if shortDescriptions.count > 20 { shortDescriptions = [:] }
            shortDescriptions[id] = text
        }
        if let note = s.dd {
            lastLongID = id
            // The page sends the description now and then and leaves it out in between, so whether it came
            // is remembered for the video; only a changed report, or the first description, is news.
            if s.desc != nil {
                if descriptionSent.count > 40 { descriptionSent = [] }
                descriptionSent.insert(id)
            }
            let noList = "; no list of songs sent"
            let line = note + (descriptionSent.contains(id) ? "; description sent" : noList)
            if let stored = descriptionNotes[id], stored.hasPrefix(note) {
                // The same report as before: what was added to it since stays; only a description arriving
                // later changes its start.
                if descriptionSent.contains(id), stored.hasPrefix(note + noList) {
                    descriptionNotes[id] = line + String(stored.dropFirst((note + noList).count))
                    EventLog.shared.note("YouTube: long video \(id), description: \(line)")
                }
            } else {
                descriptionNotes[id] = line
                if descriptionNotes.count > 20, let old = descriptionNotes.keys.first(where: { $0 != id }) { descriptionNotes[old] = nil }
                EventLog.shared.note("YouTube: long video \(id), description: \(line)")
            }
        }
        // A long video whose description lists its songs is shown one song at a time.
        let cards = (s.sh ?? []).compactMap { entry -> ShelfSong? in
            let title = (entry.t ?? "").trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : ShelfSong(title: title, artist: (entry.a ?? "").trimmingCharacters(in: .whitespaces))
        }
        // The music YouTube lists under the description: the small cards, and the credits (Song, Artist, Album).
        let credits = MusicCredits.songs(in: (s.mr ?? []).map { lockup in lockup.map { MusicCredits.Row(label: $0.l ?? "", value: $0.v ?? "") } })
        let shelf = MusicCredits.merged(cards: cards, credits: credits)
        if let seen = s.mu {
            let note = "\(seen); songs: " + (shelf.isEmpty ? "none" : shelf.prefix(4).map(\.line).joined(separator: " | "))
            if musicNotes[id] != note {
                musicNotes[id] = note
                if musicNotes.count > 20, let old = musicNotes.keys.first(where: { $0 != id }) { musicNotes[old] = nil }
                EventLog.shared.note("YouTube: video \(id), music section: \(note)")
            }
            lastMusicID = id
        }
        if s.music == true, duration >= 600 { askForPage(of: id) }
        // The songs of a long video have its captions too.
        if fetchRequest?.id != id { fetchRequest = nil }
        if let tracks = s.tr, !tracks.isEmpty { tracksSeen[id] = tracks }
        if outcomes[id] != .pending { takeAlignment(from: s, id: id, now: now) }
        if s.music != true || watchPages[id] != nil, let list = songList(for: id, description: s.music == true ? watchPages[id] : s.desc, shelf: shelf, title: s.title ?? "", channel: s.author ?? "", duration: duration), !list.isEmpty,
           showListedSong(reading, id: id, list: list, position: position, duration: duration) {
            return
        }
        if let song = HeardSpan.at(position, in: heardSongs[id] ?? []) {
            showHeardSong(reading, id: id, song: song, position: position)
            return
        }
        songStart = 0

        // A video that lists no music, has no music hashtags and is not in the Music category is not looked up.
        if s.music != true, songsOnly {
            let listing = estimating.contains(id) || trackLists[id]?.isEmpty == false
            let verdict = SongSignals.judge(category: s.cat, shelf: shelf, shelfKnown: s.shk == true, hashtags: s.ht ?? [],
                                            title: s.title ?? "", channel: s.author ?? "", listsSongs: listing)
            if case .notSong(let why) = verdict {
                if snapshot != nil { snapshot = nil }
                candidate = nil
                fetchRequest = nil
                lastText = nil
                lastVideo = "\(id) \"\(s.title ?? "")\", \(reading.browser.displayName), not looked up: \(why)"
                let skipped = BrowserVideoStatus.notASong(browser: reading.browser.displayName, title: s.title ?? "")
                if status != skipped {
                    status = skipped
                    EventLog.shared.note("YouTube: video \(id) is not looked up for lyrics: \(why)")
                }
                return
            }
        }

        var guess: YouTubeTitle.Guess
        if s.music == true {
            // The player bar names the song a moment after the video changes.
            guard let song = s.mt, !song.isEmpty,
                  let fromBar = YouTubeTitle.fromMusicBar(title: song, byline: s.mb ?? "") else { return }
            guess = fromBar
        } else {
            guess = YouTubeTitle.parse(title: s.title ?? "", channel: s.author ?? "")
            // The song YouTube lists in the video is the song, whatever the title says.
            if let listed = YouTubeTitle.listedSong(shelf, title: s.title ?? "", channel: s.author ?? "", category: s.cat, duration: duration, parsed: guess) {
                guess = listed
            }
        }
        if guess.artist.isEmpty { guess.artist = YouTubeTitle.cleanChannel(s.author ?? "") }
        guard !guess.title.isEmpty else { return }

        if snapshot?.trackID != trackID {
            let key = [trackID, guess.title, guess.artist].joined(separator: "|")
            if candidate?.key == key { candidate?.count += 1 } else { candidate = (key, 1) }
            guard (candidate?.count ?? 0) >= 2 else { return }
            EventLog.shared.note("YouTube: new video \(id) as \"\(guess.title)\" by \"\(guess.artist)\" (\(reading.browser.displayName), from \"\(s.title ?? "")\")")
            if useCaptions { decideCaptions(id: id, tracks: s.tr ?? [], songText: [guess.title, guess.artist, s.title ?? "", s.author ?? ""].joined(separator: " "), now: now) }
        }
        candidate = nil
        if outcomes[id] == .pending {
            takeCaptions(from: s, id: id, duration: duration, now: now)
            takeAlignment(from: s, id: id, now: now)
        }

        lastText = (id, s.music == true
            ? YouTubeTitle.VideoText(title: s.mt ?? "", channel: guess.artist)
            : YouTubeTitle.VideoText(title: s.title ?? "", channel: s.author ?? "", music: shelf.count <= 2 ? shelf : []))
        lastVideo = "\(id) \"\(guess.title)\" by \"\(guess.artist)\", \(reading.browser.displayName), \(String(format: "%.1f", position)) of \(String(format: "%.0f", duration)) s, \(s.paused == true ? "paused" : "playing")"
        noteChosenSpeed(s)
        let watching = BrowserVideoStatus.watching(browser: reading.browser.displayName, title: guess.title)
        if status != watching { status = watching }
        snapshot = PlaybackSnapshot(
            trackID: trackID,
            title: guess.title,
            artist: guess.artist,
            album: s.music == true ? YouTubeTitle.musicBarAlbum(byline: s.mb ?? "") ?? "" : "",
            duration: duration,
            artworkURL: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"),
            isPlaying: s.paused != true,
            position: position,
            sampledAt: reading.sampledAt,
            rate: Self.pageRate(s.r)
        )
    }

    /// Songs found by listening in long videos that list none, kept on this Mac so that they are there the next time.
    private lazy var heardSongs: [String: [HeardSpan]] = {
        guard let file = Self.heardFile, let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: [HeardSpan]].self, from: data)) ?? [:]
    }()
    /// Nil keeps them in memory only (test runs).
    static var heardFile: URL? = AppDelegate.isForTesting ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("LyricBar", isDirectory: true).appendingPathComponent("heard-songs.json")

    /// Gives a song that was heard its place in a video. Returns what that song is called from now on.
    func addHeardSong(_ song: HeardSpan, to video: String) -> String {
        heardSongs[video] = HeardSpan.adding(song, to: heardSongs[video] ?? [])
        if heardSongs.count > 300, let old = heardSongs.keys.first(where: { $0 != video }) { heardSongs[old] = nil }
        saveHeardSongs()
        return "ytchapter:\(video):\(song.key)"
    }

    private func saveHeardSongs() {
        guard let file = Self.heardFile, let data = try? JSONEncoder().encode(heardSongs) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Takes back one song that was heard, or all of them: the place in the video is listened to again.
    func forgetHeardSongs(_ trackID: String? = nil) {
        if let trackID {
            let parts = trackID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, parts[0] == "ytchapter", parts[2].hasPrefix("h") else { return }
            heardSongs[parts[1]]?.removeAll { $0.key == parts[2] }
        } else {
            heardSongs = [:]
        }
        saveHeardSongs()
    }

    /// The songs a long video lists in its description, read once per video. Nil until the page has sent the description,
    /// and while a guess for a list without times is being made.
    private func songList(for id: String, description: String?, shelf: [ShelfSong] = [], title: String, channel: String = "", duration: Double) -> [TrackList.Entry]? {
        if let known = trackLists[id] {
            // A list stays. "No list" is looked at again when the page sends a clearly longer description (the page
            // fills it in after the video starts), or a different one that does hold a list (the page's own text
            // comes first, and the whole description a moment later).
            guard known.isEmpty, let description, let judged = descriptionJudged[id] else { return known }
            let shelfNew = shelf.count >= 3 && (shelfJudged[id] ?? 0) < 3
            guard description != judged || shelfNew else { return known }
            let longer = description.count > judged.count + 30
            let holdsList = TrackList.parse(description: description, duration: duration)?.isEmpty == false
                || UntimedSongList.names(in: description) != nil || shelf.count >= 3
            guard longer || holdsList else { return known }
            trackLists[id] = nil
        }
        guard let description else { return nil }
        descriptionJudged[id] = description
        shelfJudged[id] = shelf.count
        if descriptionJudged.count > 20, let old = descriptionJudged.keys.first(where: { $0 != id }) { descriptionJudged[old] = nil }
        if let timed = TrackList.parse(description: description, duration: duration), !timed.isEmpty {
            store(list: timed, for: id, title: title, channel: channel, note: "\(timed.count) songs listed with times")
            EventLog.shared.note("YouTube: video \(id) lists \(timed.count) songs with times in its description; each is looked up on its own")
            return timed
        }
        // The description's own list, or else the music YouTube lists under it, in the order it plays.
        let fromShelf = UntimedSongList.names(in: description) == nil && shelf.count >= 3
        let listed = UntimedSongList.names(in: description) ?? (shelf.count >= 3 ? shelf.map(\.line) : nil)
        if let names = listed, let estimator = songEstimator {
            if !estimating.contains(id) {
                estimating.insert(id)
                descriptionNotes[id] = (descriptionNotes[id] ?? "") + "; \(names.count) songs listed\(fromShelf ? " by YouTube under the description" : "") without times, working out where each starts"
                EventLog.shared.note("YouTube: video \(id) names \(names.count) songs without times; working out where each starts from their lengths")
                Task { [weak self] in
                    let result = await estimator(names, title, duration)
                    guard let self else { return }
                    self.estimating.remove(id)
                    self.store(list: result.entries ?? [], for: id, title: title, channel: channel, note: result.note)
                    EventLog.shared.note("YouTube: video \(id): \(result.note)")
                }
            }
            return nil
        }
        let lines = description.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        store(list: [], for: id, title: title, channel: channel, note: "no usable list of songs in a description of \(description.count) characters on \(lines) lines")
        return []
    }

    /// The descriptions of long videos played in YouTube Music, whose own page does not have them.
    private var watchPages: [String: String] = [:]
    private var pagesAsked = Set<String>()
    private func askForPage(of id: String) {
        guard !pagesAsked.contains(id) else { return }
        pagesAsked.insert(id)
        Task { [weak self] in
            let page = await WatchPage.fetch(id: id)
            guard let self else { return }
            self.watchPages[id] = page?.list ?? ""
            self.descriptionNotes[id] = "read from the video's page on YouTube: \(page?.list.count ?? 0) characters"
            EventLog.shared.note("YouTube Music: a long video, \(id); \(page == nil ? "its page on YouTube could not be read" : "its description was read for a list of songs")")
        }
    }

    private func store(list: [TrackList.Entry], for id: String, title: String, channel: String, note: String) {
        trackLists[id] = list
        readSongs(of: list, id: id, title: title, channel: channel)
        descriptionNotes[id] = (descriptionNotes[id] ?? "") + "; " + note
        if trackLists.count > 20, let old = trackLists.keys.first(where: { $0 != id }) { trackLists[old] = nil }
    }

    /// For a list that was guessed from the songs' lengths: moves the song start nearest to where the video is
    /// now to this moment. Returns what to tell the person, or nil when no start is close enough to move.
    func markSongStart() -> String? {
        guard let snap = snapshot, snap.trackID.hasPrefix("ytchapter:") else { return nil }
        let parts = snap.trackID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let id = String(parts[1])
        guard let list = trackLists[id] else { return nil }
        let inVideo = songStart + snap.position(at: ProcessInfo.processInfo.systemUptime)
        guard let moved = TrackList.movingNearestStart(to: inVideo, in: list) else { return nil }
        trackLists[id] = moved.entries
        descriptionNotes[id] = (descriptionNotes[id] ?? "") + "; song \(moved.index + 1) moved to start at \(Int(inVideo.rounded())) s by hand"
        EventLog.shared.note("YouTube: song \(moved.index + 1) of video \(id) now starts at \(String(format: "%.0f", inVideo)) s, as the person said")
        return String(format: tr("Song %d now starts here"), moved.index + 1)
    }

    /// One song of a long video that was found by listening to it.
    private func showHeardSong(_ reading: TabReading, id: String, song: HeardSpan, position: Double) {
        let s = reading.state
        candidate = nil
        lastText = nil
        songStart = song.origin
        lastVideo = "\(id) \"\(song.title)\" by \"\(song.artist)\", found by listening, \(reading.browser.displayName), \(String(format: "%.1f", position - song.origin)) of \(Int(song.end - song.origin)) s, \(s.paused == true ? "paused" : "playing")"
        noteChosenSpeed(s)
        let watching = BrowserVideoStatus.watching(browser: reading.browser.displayName, title: song.title)
        if status != watching { status = watching }
        snapshot = PlaybackSnapshot(
            trackID: "ytchapter:\(id):\(song.key)", title: song.title, artist: song.artist, album: "", duration: song.end - song.origin,
            artworkURL: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"), isPlaying: s.paused != true, position: position - song.origin,
            sampledAt: reading.sampledAt, rate: Self.pageRate(s.r)
        )
    }

    /// One song of a long video: named from the list, timed from where it starts. False when this read can't be placed in the list.
    private func showListedSong(_ reading: TabReading, id: String, list: [TrackList.Entry], position: Double, duration: Double) -> Bool {
        let s = reading.state
        guard let index = TrackList.index(in: list, at: position), list.indices.contains(index) else { return false }
        let entry = list[index]
        // The list is being asked about: a second or two before its first song shows, so it shows under the right names.
        if settling.contains(id), snapshot?.trackID.hasPrefix("ytchapter:\(id):") != true { return true }
        var guess = YouTubeTitle.parse(title: entry.text, channel: "")
        // The uploader of a compilation is not the singer of its songs.
        if !guess.splitFromTitle { guess.artist = "" }
        if let songs = songReadings[id]?.reading.songs, songs.indices.contains(index) {
            guess = YouTubeTitle.Guess(title: songs[index].title, artist: songs[index].artist)
        }
        guard !guess.title.isEmpty else { return false }

        let trackID = "ytchapter:\(id):\(index)"
        // Moving on to the next song of the same video is not a guess: the list says so.
        let sameVideo = snapshot?.trackID.hasPrefix("ytchapter:\(id):") == true
        if snapshot?.trackID != trackID, !sameVideo {
            let key = [trackID, guess.title, guess.artist].joined(separator: "|")
            if candidate?.key == key { candidate?.count += 1 } else { candidate = (key, 1) }
            guard (candidate?.count ?? 0) >= 2 else { return true }
        }
        if snapshot?.trackID != trackID {
            EventLog.shared.note("YouTube: song \(index + 1) of \(list.count) in video \(id): \"\(guess.title)\" by \"\(guess.artist)\" (from \"\(entry.text)\", \(String(format: "%.0f", entry.start)) to \(String(format: "%.0f", entry.end)) s\(entry.estimated ? ", start guessed from the songs' lengths" : ""))")
        }
        candidate = nil
        lastText = nil
        songStart = entry.start
        let local = max(0, position - entry.start)
        lastVideo = "\(id) song \(index + 1) of \(list.count) \"\(guess.title)\" by \"\(guess.artist)\", \(reading.browser.displayName), \(String(format: "%.1f", local)) of \(String(format: "%.0f", entry.length)) s, \(s.paused == true ? "paused" : "playing")"
        noteChosenSpeed(s)
        let watching = BrowserVideoStatus.watching(browser: reading.browser.displayName, title: guess.title)
        if status != watching { status = watching }
        snapshot = PlaybackSnapshot(
            trackID: trackID,
            title: guess.title,
            artist: guess.artist,
            album: "",
            duration: entry.length,
            artworkURL: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"),
            isPlaying: s.paused != true,
            position: local,
            sampledAt: reading.sampledAt,
            rate: Self.pageRate(s.r)
        )
        return true
    }

    /// A song playing on another music site: the page's media session names it, the player says where it is.
    private func showWebPlayer(_ reading: TabReading, site: String, position: Double, duration: Double) {
        let s = reading.state
        let title = (s.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (s.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let trackID = "web:" + site + ":" + title + "|" + artist
        let name = WebPlayerSites.name(forHost: site, extra: extraSites)
        if snapshot?.trackID != trackID {
            if candidate?.key == trackID { candidate?.count += 1 } else { candidate = (trackID, 1) }
            guard (candidate?.count ?? 0) >= 2 else { return }
            EventLog.shared.note("\(name): new song \"\(title)\" by \"\(artist)\" (\(reading.browser.displayName), \(String(format: "%.0f", duration)) s long)")
        }
        candidate = nil
        fetchRequest = nil
        lastText = nil
        lastVideo = "\(name) \"\(title)\" by \"\(artist)\", \(reading.browser.displayName), \(String(format: "%.1f", position)) of \(String(format: "%.0f", duration)) s, \(s.paused == true ? "paused" : "playing")"
        noteChosenSpeed(s)
        let watching = BrowserVideoStatus.watching(browser: "\(name), \(reading.browser.displayName)", title: title)
        if status != watching { status = watching }
        snapshot = PlaybackSnapshot(
            trackID: trackID,
            title: title,
            artist: artist,
            album: s.album ?? "",
            duration: duration,
            artworkURL: s.art.flatMap { $0.hasPrefix("https://") || $0.hasPrefix("http://") ? URL(string: $0) : nil },
            isPlaying: s.paused != true,
            position: position,
            sampledAt: reading.sampledAt
        )
    }

    // MARK: Captions

    private func setAlignment(_ outcome: AlignmentCaptions, for id: String) {
        if alignments[id] == nil { alignmentOrder.append(id) }
        alignments[id] = outcome
        while alignmentOrder.count > 12 {
            let old = alignmentOrder.removeFirst()
            alignments[old] = nil
            alignmentSince[old] = nil
            alignmentWanted.remove(old)
            alignmentWantedSince[old] = nil
            pageCaptionsStuck.remove(old)
            tracksSeen[old] = nil
            songTexts[old] = nil
        }
    }

    /// Asks the page for the video's automatic captions, so the lyrics can be lined up with the video.
    /// Nothing happens when the option is off or the captions were already asked for. When the page is
    /// still busy with other captions, the request waits its turn.
    func requestAlignmentCaptions(for id: String) {
        guard useAlignment || useAutoLyrics, alignments[id] == nil, !alignmentWanted.contains(id) else { return }
        alignmentWanted.insert(id)
        alignmentWantedSince[id] = ProcessInfo.processInfo.systemUptime
        pumpAlignment(current: snapshot.flatMap { captionPlace(of: $0.trackID)?.video }, now: ProcessInfo.processInfo.systemUptime)
    }

    /// The video a song is in, and where in it the song starts.
    func captionPlace(of trackID: String) -> (video: String, start: Double)? {
        let parts = trackID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 2, parts[0] == "youtube" { return (parts.dropFirst().joined(separator: ":"), 0) }
        guard parts.count == 3, parts[0] == "ytchapter", snapshot?.trackID == trackID else { return nil }
        return (parts[1], songStart)
    }

    /// Starts the download for a wanted video once it is the one playing and the page is free.
    private func pumpAlignment(current: String?, now: TimeInterval) {
        for id in alignmentWanted where alignments[id] == nil && id == current {
            guard let tracks = tracksSeen[id], !tracks.isEmpty else {
                setAlignment(.unavailable("the video has no captions"), for: id)
                continue
            }
            if pageCaptionsStuck.contains(id) {
                setAlignment(.unavailable("the page's earlier caption download for this video did not finish"), for: id)
                continue
            }
            guard let automatic = tracks.first(where: { ($0.k ?? "") == "asr" }) else {
                let list = tracks.map { $0.lc ?? "" }.joined(separator: ", ")
                setAlignment(.unavailable("the video has no automatic captions to compare with (tracks: \(list))"), for: id)
                continue
            }
            if fetchRequest == nil {
                setAlignment(.pending, for: id)
                alignmentSince[id] = now
                fetchRequest = CaptionFetchRequest(id: id, language: automatic.lc ?? "", kind: "asr")
            } else if now - (alignmentWantedSince[id] ?? now) > 20 {
                setAlignment(.unavailable("the page was busy with other captions"), for: id)
            }
        }
    }

    func alignmentOutcome(for id: String) -> AlignmentCaptions {
        if let known = alignments[id] { return known }
        return alignmentWanted.contains(id) ? .pending : .unavailable("captions were not looked at for this video")
    }

    /// Takes in the automatic captions when the page has finished downloading them.
    private func takeAlignment(from s: BrowserVideoState, id: String, now: TimeInterval) {
        if alignments[id] == .pending {
            if let body = s.cb {
                fetchRequest = nil
                setAlignment(body.isEmpty ? .unavailable("YouTube sent an empty caption file (status \(s.cst ?? 0))") : .ready(json3: body), for: id)
            } else if s.cs == "fail" {
                fetchRequest = nil
                setAlignment(.unavailable("the page could not download the captions: \(s.ce ?? "no reason given")"), for: id)
            } else if let since = alignmentSince[id], now - since > 16 {
                fetchRequest = nil
                setAlignment(.unavailable("the captions did not arrive in 16 s"), for: id)
            }
        }
        pumpAlignment(current: id, now: now)
    }

    private func setOutcome(_ outcome: CaptionOutcome, for id: String) {
        if outcomes[id] == nil { outcomeOrder.append(id) }
        outcomes[id] = outcome
        while outcomeOrder.count > 12 {
            let old = outcomeOrder.removeFirst()
            outcomes[old] = nil
            pendingSince[old] = nil
        }
    }

    /// Chooses the caption track for a video that has just appeared, if any can be trusted.
    private func decideCaptions(id: String, tracks: [BrowserVideoState.Track], songText: String, now: TimeInterval) {
        guard outcomes[id] == nil else { return }
        guard !tracks.isEmpty else {
            setOutcome(.unavailable("the video has no captions"), for: id)
            return
        }
        let offered = tracks.map { CaptionTrack(languageCode: $0.lc ?? "", isAutoGenerated: ($0.k ?? "") == "asr") }
        guard let index = YouTubeCaptions.pick(offered, songText: songText) else {
            let list = offered.map { "\($0.languageCode)\($0.isAutoGenerated ? " (automatic)" : "")" }.joined(separator: ", ")
            setOutcome(.unavailable("no caption track a person wrote in the language of the song (tracks: \(list))"), for: id)
            return
        }
        songTexts[id] = songText
        setOutcome(.pending, for: id)
        pendingSince[id] = now
        fetchRequest = CaptionFetchRequest(id: id, language: tracks[index].lc ?? "", kind: tracks[index].k ?? "")
    }

    /// Takes in the caption file when the page has finished downloading it.
    private func takeCaptions(from s: BrowserVideoState, id: String, duration: Double, now: TimeInterval) {
        guard outcomes[id] == .pending else { return }
        if let body = s.cb {
            fetchRequest = nil
            if body.isEmpty {
                setOutcome(.unavailable("YouTube sent an empty caption file (status \(s.cst ?? 0))"), for: id)
                return
            }
            let cues = YouTubeCaptions.parse(json3: body)
            let isMusic = s.music == true || s.cat == "Music"
            let sung = YouTubeCaptions.songLines(cues, isMusic: isMusic)
            if cues.isEmpty {
                setOutcome(.unavailable("the caption file held no lines that could be read (status \(s.cst ?? 0), \(body.count) characters)"), for: id)
            } else if sung.isEmpty {
                let category = (s.cat ?? "").isEmpty ? "unknown" : (s.cat ?? "")
                setOutcome(.unavailable("the captions are not marked with ♪ and the video's category is \(category), not Music"), for: id)
            } else if YouTubeCaptions.isLikelyTranslation(sung.map(\.text), songText: songTexts[id] ?? "") {
                setOutcome(.unavailable("the captions are in another script than the song's title, so they are a translation, not the words sung"), for: id)
            } else if !YouTubeCaptions.isUsable(sung, duration: duration) {
                setOutcome(.unavailable("the captions held \(sung.count) sung lines, too few or too bunched up to be the lyrics"), for: id)
            } else {
                let lrc = YouTubeCaptions.lrc(from: sung)
                setOutcome(.ready(lrc: lrc, lineCount: sung.count), for: id)
                EventLog.shared.note("YouTube: the video's own captions are ready (\(sung.count) lines)")
            }
        } else if s.cs == "fail" {
            fetchRequest = nil
            pageCaptionsStuck.insert(id)
            setOutcome(.unavailable("the page could not download the captions: \(s.ce ?? "no reason given")"), for: id)
        } else if let since = pendingSince[id], now - since > 16 {
            fetchRequest = nil
            pageCaptionsStuck.insert(id)
            setOutcome(.unavailable("the captions did not arrive in 16 s"), for: id)
        }
    }

    func videoText(for id: String) -> YouTubeTitle.VideoText? {
        lastText?.id == id ? lastText?.text : nil
    }

    /// The language of the video's automatic captions, which YouTube makes by listening: the
    /// language that is spoken or sung. Nil when the video has none.
    func spokenLanguage(for id: String) -> String? {
        tracksSeen[id]?.first { ($0.k ?? "") == "asr" }?.lc
    }

    func captionOutcome(for id: String) -> CaptionOutcome {
        outcomes[id] ?? .unavailable("captions were not looked at for this video")
    }

    /// The speed a page reports, or normal speed when it says something that makes no sense.
    private static func pageRate(_ value: Double?) -> Double {
        guard let value, value.isFinite, value >= 0.1, value <= 4 else { return 1 }
        return value
    }

    // MARK: Seeking

    /// Jumps the video to `seconds`.
    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0, var current = snapshot, let tab = lastTab else { return }
        let target = current.duration > 1 ? min(seconds, current.duration - 0.5) : seconds
        let now = ProcessInfo.processInfo.systemUptime
        current.position = target
        current.sampledAt = now
        snapshot = current
        // A song of a longer video is timed from where it starts; the page wants the video's own time.
        let inVideo = current.trackID.hasPrefix("ytchapter:") ? target + songStart : target
        let number = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), inVideo)
        let js = "(function(){var v=document.querySelector('video');if(!v||!(v.duration>0)){v=document.querySelector('audio');}if(v){v.currentTime=\(number);}return 'ok';})()"
        EventLog.shared.note(String(format: "YouTube: jumped to %.1f s on a click", inVideo))
        runInTab(tab.browser, window: tab.window, tab: tab.tab, js: js)
    }

    // MARK: Play, pause, next and back

    /// Plays or pauses the video, and shows it at once instead of at the next look at the tab.
    func togglePlayPause() {
        guard var current = snapshot, let tab = lastTab else { return }
        let now = ProcessInfo.processInfo.systemUptime
        current.position = current.position(at: now)
        current.sampledAt = now
        current.isPlaying.toggle()
        snapshot = current
        let js = "(function(){var v=document.querySelector('video');if(!v||!(v.duration>0)){v=document.querySelector('audio');}if(v){if(v.paused){v.play();}else{v.pause();}}return 'ok';})()"
        EventLog.shared.note(current.isPlaying ? "YouTube: play pressed in the panel" : "YouTube: pause pressed in the panel")
        runInTab(tab.browser, window: tab.window, tab: tab.tab, js: js)
    }

    /// The next or the previous song. In a video split into songs that is the next or the
    /// previous one of the list; otherwise the page's own next and back buttons are pressed.
    func skip(forward: Bool) {
        guard let snap = snapshot, let tab = lastTab else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if snap.trackID.hasPrefix("ytchapter:"), snap.trackID.split(separator: ":").last.flatMap({ Int($0) }) != nil {
            let parts = snap.trackID.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, let index = Int(parts[2]), let list = trackLists[String(parts[1])],
                  let target = TrackList.skipTarget(in: list, current: index, playedSeconds: snap.position(at: now), forward: forward)
            else { return }
            let number = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), list[target].start + 0.05)
            let js = "(function(){var v=document.querySelector('video');if(!v||!(v.duration>0)){v=document.querySelector('audio');}if(v){v.currentTime=\(number);}return 'ok';})()"
            EventLog.shared.note("YouTube: \(forward ? "next" : "previous") song pressed in the panel, to song \(target + 1) of \(list.count)")
            runInTab(tab.browser, window: tab.window, tab: tab.tab, js: js)
            return
        }
        let button = forward ? ".ytp-next-button, ytmusic-player-bar .next-button" : ".ytp-prev-button, ytmusic-player-bar .previous-button"
        // With no previous video to go back to, "back" starts this one over.
        let restart = forward ? "false" : "true"
        let js = "(function(){var b=document.querySelector('\(button)');if(b&&b.offsetParent!==null){b.click();return 'ok';}var v=document.querySelector('video');if(!v||!(v.duration>0)){v=document.querySelector('audio');}if(v&&\(restart)){v.currentTime=0;}return 'none';})()"
        EventLog.shared.note("YouTube: \(forward ? "next" : "previous") pressed in the panel")
        runInTab(tab.browser, window: tab.window, tab: tab.tab, js: js)
    }

    // MARK: Testing

    /// The self-test has no browser, so it hands over a video and the state of its captions.
    func setAlignmentForTesting(id: String, _ outcome: AlignmentCaptions) {
        setAlignment(outcome, for: id)
    }

    func setForTesting(snapshot value: PlaybackSnapshot?, outcome: CaptionOutcome? = nil) {
        if let value, let outcome { setOutcome(outcome, for: String(value.trackID.dropFirst("youtube:".count))) }
        snapshot = value
    }

    /// The list of songs the app settles on for a long video, given what the page sent as its description.
    func songListForTesting(id: String, description: String?, title: String, duration: Double) -> [TrackList.Entry]? {
        songList(for: id, description: description, title: title, duration: duration)
    }

    /// A reading of a YouTube tab handed over as the page's JSON would be, twice (a video must look the same twice).
    func readForTesting(json: String) {
        guard let data = json.data(using: .utf8), let state = try? JSONDecoder().decode(BrowserVideoState.self, from: data) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let reading = TabReading(browser: .chrome, window: 1, tab: 1, state: state, sampledAt: now)
        show(reading, now: now)
        show(reading, now: now)
    }

    func pinStatusForTesting(_ value: BrowserVideoStatus?) {
        pinnedStatus = value
        if let value { status = value }
    }

    // MARK: Reports

    private static func status(for problem: BrowserProblem) -> BrowserVideoStatus {
        switch problem {
        case .automationDenied(let browser): return .needsAutomation(browser: browser.displayName)
        case .javascriptOff(let browser): return .needsJavaScript(browser: browser.displayName)
        case .other(let browser, let message): return .failed(browser: browser.displayName, message: message)
        }
    }

    private static func describe(_ problem: BrowserProblem) -> String {
        switch problem {
        case .automationDenied(let browser): return "\(browser.displayName): macOS has not allowed LyricBar to control it (-1743)"
        case .javascriptOff(let browser): return "\(browser.displayName): \"Allow JavaScript from Apple Events\" is off"
        case .other(let browser, let message): return "\(browser.displayName): \(message)"
        }
    }

    func diagnosticLines() -> [String] {
        guard enabled else { return ["YouTube in the browser: off"] }
        var out = ["YouTube in the browser: on, captions \(useCaptions ? "on" : "off"), \(scans) scans, the last took \(String(format: "%.2f", lastScanSeconds)) s"]
        out.append("  browsers running: \(VideoBrowser.allCases.filter(\.isRunning).map(\.displayName).joined(separator: ", ").nilIfEmpty ?? "none")")
        out.append("  now: \(String(describing: status))")
        out.append("  last video: \(lastVideo)")
        if let lastProblem { out.append("  problem: \(lastProblem)") }
        if let id = lastLongID, let note = descriptionNotes[id] { out.append("  last long video \(id), its description: \(note)") }
        if let id = lastMusicID, let note = musicNotes[id] { out.append("  music section of video \(id): \(note)") }
        if let id = snapshot?.trackID.dropFirst("youtube:".count), let outcome = outcomes[String(id)] {
            switch outcome {
            case .pending: out.append("  captions: downloading")
            case .ready(_, let count): out.append("  captions: using the video's own, \(count) lines")
            case .unavailable(let why): out.append("  captions: not used, \(why)")
            }
        }
        return out
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
