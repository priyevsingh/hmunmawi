import Foundation

/// The JavaScript that runs in Studio's own Flow tab. It reads, and presses only free buttons; what uses credits is never
/// pressed from here.
public enum FlowScript {
    static func text(_ s: String) -> String { String(decoding: (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8), as: UTF8.self) }

    /// Everything a decision needs, in one look. Keeps the list of buttons for the next step.
    public static let view = #"""
    (function(){
    var one=function(s){return (s||'').replace(/\s+/g,' ').trim()};
    var vis=function(e){var r=e.getBoundingClientRect();return r.width>0&&r.height>0&&getComputedStyle(e).visibility!=='hidden'};
    var all=function(s,r){return Array.prototype.slice.call((r||document).querySelectorAll(s))};
    var L=function(e){return one(e.getAttribute('aria-label')||e.innerText).slice(0,200)};
    var R=function(e){return e.getAttribute('role')||(e.tagName==='BUTTON'?'button':'link')};
    // Flow keeps a picture's or clip's own menu hidden until the pointer is over it.
    var tile='flow-image-tile,flow-video-tile';
    // Pictures shown in the chat's history aren't in the prompt box any more.
    var els=all('button,a[href],[role=button],[role=menuitem],[role=option],[role=switch]').filter(function(e){return !e.closest('flow-chat-ingredient-row')&&(vis(e)||(!!e.closest(tile)&&e.getBoundingClientRect().width>0))});
    window.__hmFlow=els;
    var items=els.map(function(e,i){var c=e.getAttribute('aria-checked');return {i:i,role:R(e),label:L(e),aria:!!e.getAttribute('aria-label'),on:!(e.disabled||e.getAttribute('aria-disabled')==='true'),checked:c===null?null:c==='true'}});
    var from=-1;items.forEach(function(x){if(from<0&&x.label.indexOf('left_panel_close')===0)from=x.i});
    var tiles=items.filter(function(x){return x.i>from&&x.role==='button'&&x.label.replace(/^[a-z0-9_]+ /,'')==='More options'&&!els[x.i].closest('header')}).map(function(x){
      var b=els[x.i],media=[];
      for(var k=0;k<12&&b&&!media.length;k++){b=b.parentElement;if(!b||b.querySelector('.ProseMirror')){b=null;break}media=all('img,video',b)}
      var out=[];
      media.forEach(function(m){[m.getAttribute('src'),m.currentSrc,m.getAttribute('poster')].forEach(function(s){if(s)out.push(s)});all('source',m).forEach(function(s){if(s.src)out.push(s.src)})});
      if(b){all('a[href]',b).forEach(function(a){out.push(a.href)});[b].concat(media).forEach(function(n){Array.prototype.slice.call(n.attributes).forEach(function(a){if(/^(id|data-.*id)$/.test(a.name)&&a.value)out.push(a.value)})})}
      return {menu:x.i,sources:out.slice(0,20).map(function(s){return s.slice(0,1500)})};
    });
    var yes=['Approve','Confirm','Allow','Generate'];
    var asks=items.filter(function(x){return x.role==='button'&&yes.indexOf(x.label.replace(/^[a-z0-9_]+ /,''))>=0}).map(function(x){
      var n=els[x.i],t='';
      for(var k=0;k<7&&n;k++){n=n.parentElement;if(n&&/credit/i.test(n.innerText||'')){t=one(n.innerText).slice(0,600);break}}
      return {i:x.i,label:x.label,text:t};
    });
    var who=document.querySelector('[aria-label^="Google Account"]');
    var boxes=all('.ProseMirror[contenteditable=true]').filter(vis);
    return JSON.stringify({url:location.href,account:who?who.getAttribute('aria-label'):'',text:(document.body.innerText||'').slice(0,60000),items:items,tiles:tiles,
      dialogs:all('[role=dialog],[role=alertdialog]').filter(vis).map(function(d){return one(d.innerText).slice(0,800)}),asks:asks,
      robotCheck:all('iframe').some(function(f){return vis(f)&&f.getBoundingClientRect().width>100&&/captcha/i.test(f.src)}),
      boxes:boxes.length,written:boxes.length?boxes[0].innerText.slice(0,10000):''});
    })()
    """#

    /// Presses a free button of the last look, if it is still there under the same name.
    public static func press(_ item: FlowView.Item) -> String {
        #"""
        (function(){var e=(window.__hmFlow||[])[\#(item.i)];
        if(!e||!e.isConnected)return 'gone';
        var l=(e.getAttribute('aria-label')||e.innerText||'').replace(/\s+/g,' ').trim().slice(0,200);
        if(l!==\#(text(item.label)))return 'changed';
        if(/generat|create|confirm|approve|allow|accept|buy|purchase|upgrade|credit/i.test(l))return 'refused';
        if(e.disabled||e.getAttribute('aria-disabled')==='true')return 'off';
        e.scrollIntoView({block:'nearest'});
        ['pointerdown','mousedown','pointerup','mouseup','click'].forEach(function(t){e.dispatchEvent(new (t.indexOf('pointer')===0?PointerEvent:MouseEvent)(t,{bubbles:true,cancelable:true,button:0,composed:true}))});
        return 'pressed'})()
        """#
    }

    /// Where a button of the last look is, after bringing it into view. "{}" when it is gone or has another name now.
    public static func spot(_ item: FlowView.Item) -> String {
        #"""
        (function(){var e=(window.__hmFlow||[])[\#(item.i)];
        if(!e||!e.isConnected)return '{}';
        var l=(e.getAttribute('aria-label')||e.innerText||'').replace(/\s+/g,' ').trim().slice(0,200);
        if(l!==\#(text(item.label)))return '{}';
        var b=e.getBoundingClientRect();
        if(b.top<0||b.left<0||b.bottom>innerHeight||b.right>innerWidth){e.scrollIntoView({block:'center',behavior:'instant'});b=e.getBoundingClientRect()}
        var x=b.left+b.width/2,y=b.top+b.height/2,h=document.elementFromPoint(x,y);
        return JSON.stringify({x:x,y:y,innerWidth:innerWidth,innerHeight:innerHeight,outerWidth:outerWidth,outerHeight:outerHeight,screenX:screenX,screenY:screenY,
          hit:!!h&&(e.contains(h)||h.contains(e)),visible:document.visibilityState==='visible',on:!(e.disabled||e.getAttribute('aria-disabled')==='true')})})()
        """#
    }

    /// Closes menus and panels: a click beside them, and Escape.
    public static let closePanels = #"""
    (function(){Array.prototype.slice.call(document.querySelectorAll('.cdk-overlay-backdrop')).forEach(function(e){e.click()});
    (document.activeElement||document.body).dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',code:'Escape',keyCode:27,bubbles:true,cancelable:true}));return 'closed'})()
    """#

    /// Puts the text into the prompt box the way a paste does.
    public static func write(_ words: String) -> String {
        #"""
        (function(){var e=document.querySelector('.ProseMirror[contenteditable=true]');if(!e)return 'no box';e.focus();var d=new DataTransfer();d.setData('text/plain',\#(text(words)));
        e.dispatchEvent(new ClipboardEvent('paste',{clipboardData:d,bubbles:true,cancelable:true}));return 'written'})()
        """#
    }

    /// From here on a file button keeps its field instead of opening the Mac's file panel. Undone by `handIn` and `letGo`.
    public static let catchFileField = #"""
    (function(){if(!window.__hmClick){window.__hmClick=HTMLInputElement.prototype.click;HTMLInputElement.prototype.click=function(){if(this.type==='file'){window.__hmField=this;return}return window.__hmClick.apply(this,arguments)}}
    window.__hmField=null;window.__hmPart='';return 'ready'})()
    """#
    public static let letGo = #"""
    (function(){if(window.__hmClick){HTMLInputElement.prototype.click=window.__hmClick;window.__hmClick=null}window.__hmField=null;window.__hmPart='';return 'done'})()
    """#
    public static let hasFileField = "(function(){return window.__hmField?'yes':'no'})()"
    public static func part(_ base64: Substring) -> String { "(function(){window.__hmPart=(window.__hmPart||'')+'\(base64.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) })';return window.__hmPart.length+''})()" }
    public static func handIn(_ name: String) -> String {
        #"""
        (function(){var f=window.__hmField,p=window.__hmPart;if(!f)return 'no field';
        var b=atob(p),u=new Uint8Array(b.length);for(var i=0;i<b.length;i++)u[i]=b.charCodeAt(i);
        var d=new DataTransfer();d.items.add(new File([u],\#(text(name)),{type:'image/jpeg'}));f.files=d.files;
        ['input','change'].forEach(function(t){f.dispatchEvent(new Event(t,{bubbles:true}))});
        if(window.__hmClick){HTMLInputElement.prototype.click=window.__hmClick;window.__hmClick=null}
        window.__hmField=null;window.__hmPart='';return 'handed in '+u.length})()
        """#
    }
}
