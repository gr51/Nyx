// 提供同源兼容页面的请求与取消传输，并将带请求体的 fetch 转到 Flutter 后端契约。
package app.nyx.nyx.compatibility

import org.json.JSONObject

internal object StCompatTransportScript {
    fun create(prefix: String, documentId: String): String = """
        (function(){'use strict';
        try {
          if (window.parent !== window && window.parent.location.origin === location.origin &&
              window.parent.__nyxCompatBridge) {
            window.__nyxCompatBridge = window.parent.__nyxCompatBridge;
            return;
          }
        } catch (_) {}
        const pending = new Map(), streams = new Map();
        let serial = 0, closed = false;
        const documentId = ${JSONObject.quote(documentId)};
        const nativePrompt = window.prompt.bind(window);
        const bridge = window.__nyxCompatBridge = {
          transportDocumentId: documentId,
          request(method, params) {
            if (closed) return Promise.reject(Error('unavailable'));
            if (pending.size >= 128) return Promise.reject(Error('limit'));
            const id = ++serial;
            return new Promise((resolve,reject) => {
              const timer = setTimeout(() => {
                pending.delete(id); reject(Error('timeout'));
              }, method.startsWith('generate.') || method === 'http.request' ? 600000 : 30000);
              pending.set(id,{resolve,reject,timer});
              try {
                const payload = JSON.stringify({documentId,id,method,params});
                if (payload.length > 12582912) throw Error('limit');
                if (nativePrompt(${JSONObject.quote(prefix)} + payload,'') !== 'accepted') throw Error('unavailable');
              } catch (error) {
                clearTimeout(timer); pending.delete(id); reject(error);
              }
            });
          },
          settle(document, id, value, error) {
            if (document !== documentId) return;
            const item = pending.get(id);
            if (!item) return;
            clearTimeout(item.timer); pending.delete(id);
            if (error) item.reject(Object.assign(Error(error),{code:error})); else item.resolve(value);
          },
          closeTransport() {
            closed = true;
            pending.forEach(item => {clearTimeout(item.timer);item.reject(Error('unavailable'));});
            pending.clear();
            streams.forEach(item => item.fail(Error('unavailable')));
            streams.clear();
          },
          httpChunk(document, id, body, done, error) {
            if (closed || document !== documentId) return false;
            const item = streams.get(id);
            if (!item) return false;
            if (error) item.fail(Error('stream_failed'));
            else {
              if (body) item.controller.enqueue(decode(body));
              if (done) { item.controller.close(); item.cleanup(); }
            }
            return true;
          }
        };
        const encode = bytes => {
          let text = '';
          for (let i=0;i<bytes.length;i+=8192) text += String.fromCharCode(...bytes.subarray(i,i+8192));
          return btoa(text);
        };
        const decode = text => Uint8Array.from(atob(text), char => char.charCodeAt(0));
        const originalFetch = window.fetch.bind(window);
        window.fetch = async (input, init) => {
          const request = new Request(input,init), url = new URL(request.url,location.href);
          if (url.origin !== location.origin) return originalFetch(request);
          if (!(url.pathname === '/csrf-token' || url.pathname === '/api' || url.pathname.startsWith('/api/')))
            return originalFetch(request);
          if (request.signal.aborted) throw new DOMException('Aborted','AbortError');
          const headers = Object.fromEntries(request.headers.entries());
          let body = null, avatarForm = null;
          if (request.method !== 'GET' && request.method !== 'HEAD') {
            if ((headers['content-type'] ?? '').startsWith('multipart/form-data')) {
              if (url.pathname !== '/api/avatars/upload') throw Error('invalid');
              const form = await request.formData(), file = form.get('avatar');
              if (!(file instanceof Blob) || file.size > 8388608) throw Error('limit');
              const overwriteName = form.get('overwrite_name');
              avatarForm = {bytes:encode(new Uint8Array(await file.arrayBuffer())),overwriteName};
            } else {
              const bytes = new Uint8Array(await request.arrayBuffer());
              if (bytes.length > 11185836) throw Error('limit');
              body = encode(bytes);
            }
          }
          const requestId = 'http-' + (++serial);
          const abort = () => { bridge.request('http.cancel',{requestId}).catch(()=>{}); };
          let rejectAbort;
          const aborted = new Promise((_,reject) => { rejectAbort = reject; });
          // 在发起通道请求前登记流，避免首块与响应头跨通道到达顺序不同。
          const cleanup = () => { streams.delete(requestId); request.signal.removeEventListener('abort',onAbort); };
          const item = {controller:null, cleanup, fail(error) { this.controller.error(error); cleanup(); }};
          const stream = new ReadableStream({
            start(controller) { item.controller = controller; },
            cancel() { abort(); cleanup(); }
          });
          const onAbort = () => {
            const error = new DOMException('Aborted','AbortError');
            abort(); if (streams.has(requestId)) item.fail(error); rejectAbort(error);
          };
          streams.set(requestId,item);
          request.signal.addEventListener('abort',onAbort,{once:true});
          try {
            if (request.signal.aborted) throw new DOMException('Aborted','AbortError');
            const result = await Promise.race([aborted, bridge.request('http.request',{
              requestId, method:request.method,target:url.pathname+url.search,headers,body,avatarForm
            })]);
            const empty = [204,205,304].includes(result.status) || request.method === 'HEAD';
            if (!result.stream || empty) { cleanup(); if (result.stream) abort(); }
            return new Response(empty ? null : result.stream ? stream : decode(result.body),
              {status:result.status,headers:result.headers});
          } catch (error) {
            if (streams.has(requestId)) item.fail(error);
            abort(); throw error;
          }
        };
        // jQuery 等扩展通过 XHR 写 API；复用 fetch 通道以保留请求体与取消语义。
        const xhrTargets = new WeakSet();
        bridge.installXhr = target => {
          const prototype = target.XMLHttpRequest.prototype;
          if (xhrTargets.has(prototype)) return;
          xhrTargets.add(prototype);
          const records = new WeakMap();
          const original = Object.fromEntries(['open','send','abort','setRequestHeader','getResponseHeader','getAllResponseHeaders']
            .map(name => [name,prototype[name]]));
          const properties = ['readyState','status','statusText','responseURL','response','responseText','responseXML'];
          prototype.open = function(method, address, async = true, user, password) {
            const previous = records.get(this);
            if (previous) { previous.controller.abort(); clearTimeout(previous.timer); previous.finished = true; }
            records.delete(this); properties.forEach(name => { delete this[name]; });
            const url = new URL(address,target.location.href);
            if (url.origin !== location.origin || !(url.pathname === '/csrf-token' || url.pathname === '/api' || url.pathname.startsWith('/api/')))
              return original.open.apply(this,arguments);
            if (!async || user || password) throw new DOMException('Unsupported compatibility request','NotSupportedError');
            const item = {method,url:url.href,headers:new Headers(),controller:new AbortController(),
              readyState:1,status:0,statusText:'',responseURL:'',response:null,responseText:'',responseXML:null,
              finished:false,sent:false,timer:null,responseHeaders:new Headers()};
            original.open.call(this,method,url.href,true);
            records.set(this,item);
            properties.forEach(name => Object.defineProperty(this,name,{configurable:true,get:()=>item[name]}));
          };
          prototype.setRequestHeader = function(name,value) {
            const item = records.get(this);
            if (!item) return original.setRequestHeader.apply(this,arguments);
            if (item.sent) throw new DOMException('Already sent','InvalidStateError');
            item.headers.append(name,value);
          };
          prototype.getResponseHeader = function(name) {
            const item = records.get(this);
            return item ? item.responseHeaders.get(name) : original.getResponseHeader.apply(this,arguments);
          };
          prototype.getAllResponseHeaders = function() {
            const item = records.get(this);
            return item ? [...item.responseHeaders].map(([key,value])=>key+': '+value+'\r\n').join('') : original.getAllResponseHeaders.call(this);
          };
          const emit = (xhr,name) => xhr.dispatchEvent(new target.ProgressEvent(name));
          const finish = (xhr,item,name) => {
            if (item.finished) return;
            item.finished = true; clearTimeout(item.timer); item.readyState = 4;
            if (name !== 'load') { item.status = 0; item.response = null; item.responseText = ''; }
            emit(xhr,'readystatechange'); emit(xhr,name); emit(xhr,'loadend');
          };
          prototype.abort = function() {
            const item = records.get(this);
            if (!item) return original.abort.call(this);
            item.controller.abort();
            if (item.sent && !item.finished) finish(this,item,'abort');
            item.readyState = 0;
          };
          prototype.send = function(body = null) {
            const item = records.get(this);
            if (!item) return original.send.apply(this,arguments);
            if (item.sent || item.finished) throw new DOMException('Already sent','InvalidStateError');
            item.sent = true; emit(this,'loadstart');
            if (this.timeout > 0) item.timer = setTimeout(() => {
              finish(this,item,'timeout'); item.controller.abort();
            },this.timeout);
            if (body instanceof target.Document) body = new target.XMLSerializer().serializeToString(body);
            if (typeof body === 'string' && !item.headers.has('content-type'))
              item.headers.set('content-type','text/plain;charset=UTF-8');
            target.fetch(item.url,{method:item.method,headers:item.headers,
              body:['GET','HEAD'].includes(item.method.toUpperCase()) ? null : body,signal:item.controller.signal})
              .then(async response => {
                if (item.finished) return;
                item.status = response.status; item.statusText = response.statusText; item.responseURL = item.url;
                item.responseHeaders = response.headers; item.readyState = 2; emit(this,'readystatechange');
                item.readyState = 3; emit(this,'readystatechange');
                const bytes = await response.arrayBuffer();
                if (item.finished) return;
                if (this.responseType === 'arraybuffer') item.response = bytes;
                else if (this.responseType === 'blob') item.response = new target.Blob([bytes],{type:response.headers.get('content-type')??''});
                else {
                  const text = new TextDecoder().decode(bytes);
                  if (this.responseType === 'json') { try { item.response = JSON.parse(text); } catch (_) { item.response = null; } }
                  else if (this.responseType === 'document') item.response = item.responseXML = new target.DOMParser().parseFromString(text,'text/html');
                  else item.response = item.responseText = text;
                }
                emit(this,'progress'); finish(this,item,'load');
              }).catch(() => finish(this,item,item.controller.signal.aborted?'abort':'error'));
          };
        };
        bridge.installXhr(window);
        function viewport() {
          const height = window.visualViewport?.height ?? window.innerHeight;
          document.documentElement?.style.setProperty('--TH-viewport-height',height+'px');
        }
        window.visualViewport?.addEventListener('resize',viewport);
        window.addEventListener('resize',viewport);
        document.addEventListener('DOMContentLoaded',viewport,{once:true});
        })();
    """.trimIndent()
}
