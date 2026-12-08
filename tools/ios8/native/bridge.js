/* ES5 adapter for the existing Minstrel renderer. No Cordova runtime. */
(function () {
    "use strict";
    var pending = {}, queue = [], sequence = 0, scheduled = false, token = null, trace = [];
    var documentID = String(Date.now()) + "-" + String(Math.random()).slice(2);
    var frame=null, wakeups=0, retry=null, attempts=0;
    function flush() {
        scheduled=false;
        if(!token||!queue.length)return;
        if(!document.body){scheduled=true;setTimeout(flush,25);return;}
        if(++attempts>30){
            var expired=queue.splice(0,queue.length);
            expired.forEach(function(r){window.MinstrelNative.resolve(r.id,false,"Native bridge timeout");});
            attempts=0;return;
        }
        var url="minstrel-native://dispatch/"+token+"?wake="+(++wakeups);
        if(frame&&frame.contentWindow&&frame.parentNode) frame.contentWindow.location=url;
        else {
            frame=document.createElement("iframe");frame.style.display="none";frame.src=url;document.body.appendChild(frame);
        }
        // UIWebView may drop an iframe navigation while its DOM changes.
        // Retry only while there are queued calls; no idle polling.
        if(retry!==null)clearTimeout(retry);
        retry=setTimeout(function(){retry=null;if(queue.length)flush();},200);
    }
    function exec(ok, fail, service, action, args) {
        var id = documentID + ":" + (++sequence);
        if (typeof ok === "function" || typeof fail === "function") pending[id] = [ok,fail];
        trace.push(service+"."+action); if(trace.length>30)trace.shift();
        queue.push({id:id, service:service, action:action, args:args || []});
        if (!scheduled&&retry===null) { scheduled = true; setTimeout(flush, 0); }
    }
    function event(name) {
        var ev = document.createEvent("Events"); ev.initEvent(name,false,false); document.dispatchEvent(ev);
    }
    window.MinstrelNative = {
        exec:exec,
        documentID:documentID,
        debug:function(){return {connected:!!token,queued:queue.length,pending:Object.keys(pending).length,trace:trace,wakeups:wakeups,attempts:attempts};},
        connect:function(value) { if(token) return; token=value; event("deviceready"); if(queue.length) flush(); },
        drain:function() { if(retry!==null){clearTimeout(retry);retry=null;} attempts=0;var batch=queue.splice(0,32); if(queue.length&&!scheduled){scheduled=true;setTimeout(flush,0);} return JSON.stringify(batch); },
        resolve:function(id,success,value) { var pair=pending[id]; delete pending[id]; if(pair&&typeof pair[success?0:1]==="function")pair[success?0:1](value); },
        lifecycle:event
    };
}());
