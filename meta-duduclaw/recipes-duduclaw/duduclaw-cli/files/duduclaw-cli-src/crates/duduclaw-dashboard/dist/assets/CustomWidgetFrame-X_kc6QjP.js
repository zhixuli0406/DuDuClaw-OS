import{S as e,g as t}from"./auth-store-B9LzrC7o.js";import{r as n}from"./api-BNHA0J9c.js";import{o as r,t as i}from"./callable-agents-store-BKkMPmrC.js";import{l as a,t as o}from"./useIntl-DgMd_Wvw.js";import{Bt as s,Gt as c,Wt as l,zt as u}from"./mds-NBS6mPV6.js";import{t as d}from"./data-scope-1LHcrCfl.js";import{n as f}from"./theme-store-DxeFcFMT.js";var p=e(t(),1),m=10,h={"agents.summary":async()=>{let e=i(),t=JSON.stringify([e,null]),[a]=await Promise.all([n.agents.list(),r.getState().load(t)]),o=r.getState().entries[t],s=o?.agents??null,c=o?.unrestricted===!0;return{agents:(e===i()?d(a.agents,s,c):[]).map(e=>({name:e.name,display_name:e.display_name,role:e.role,department:e.department??``,archived:!!e.archived}))}},"tasks.summary":async()=>{let e=await n.tasks.list(),t={},r=new Date,i=e=>{if(!e)return!1;let t=new Date(e);return t.getFullYear()===r.getFullYear()&&t.getMonth()===r.getMonth()&&t.getDate()===r.getDate()};for(let n of e.tasks)t[n.status]=(t[n.status]??0)+1;return{total:e.tasks.length,by_status:t,completed_today:e.tasks.filter(e=>i(e.completed_at)).length,recent:e.tasks.slice(0,10).map(e=>({id:e.id,title:e.title,status:e.status,assignee:e.assigned_to||``,completed_at:e.completed_at??null}))}},"cost.summary":()=>n.cost.summary(24),"channels.status":async()=>({channels:(await n.channels.status()).channels.map(e=>({channel:e.name,connected:e.connected}))}),"system.status":()=>n.system.status()};Object.keys(h);var g=15e3,_=new Map;function v(e,t){let n=Date.now(),r=_.get(e);if(r&&n-r.at<g)return r.promise;let i=t().catch(t=>{throw _.delete(e),t});return _.set(e,{at:n,promise:i}),i}async function y(e,t){if(e.type!==`duduclaw:rpc`)return null;let n=Date.now();for(;t.length>0&&n-t[0]>1e3;)t.shift();if(t.length>=m)return{seq:e.seq,ok:!1,error:`rate limit exceeded (10 req/s)`};t.push(n);let r=h[e.method];if(!r)return{seq:e.seq,ok:!1,error:`method '${e.method}' is not allowed`};try{let t=await(e.method===`agents.summary`?r():v(e.method,r));return{seq:e.seq,ok:!0,result:t}}catch(t){return{seq:e.seq,ok:!1,error:t instanceof Error?t.message:String(t)}}}var b=`default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:`,x=`
(function () {
  var seq = 0, pending = {}, themeCbs = [], theme = null;
  window.duduclaw = {
    call: function (method, params) {
      return new Promise(function (resolve, reject) {
        var id = ++seq;
        pending[id] = { resolve: resolve, reject: reject };
        parent.postMessage({ type: 'duduclaw:rpc', seq: id, method: method, params: params || {} }, '*');
        setTimeout(function () {
          if (pending[id]) { delete pending[id]; reject(new Error('duduclaw.call timeout')); }
        }, 15000);
      });
    },
    onTheme: function (cb) { themeCbs.push(cb); if (theme) cb(theme); },
  };
  window.addEventListener('message', function (e) {
    var d = e.data || {};
    if (d.type === 'duduclaw:rpc:result' && pending[d.seq]) {
      var p = pending[d.seq]; delete pending[d.seq];
      d.ok ? p.resolve(d.result) : p.reject(new Error(d.error || 'bridge error'));
    } else if (d.type === 'duduclaw:theme') {
      theme = d.mode;
      document.documentElement.setAttribute('data-theme', d.mode);
      themeCbs.forEach(function (cb) { cb(d.mode); });
    }
  });
  var report = function () {
    parent.postMessage({ type: 'duduclaw:resize', height: document.documentElement.scrollHeight }, '*');
  };
  new ResizeObserver(report).observe(document.documentElement);
  window.addEventListener('load', report);
})();
`,S=`
:root { color-scheme: light; --bg: transparent; --fg: #1c1917; --muted: #78716c; --accent: #cc8b2d; --card: #fafaf9; --border: #e7e5e4; }
:root[data-theme="dark"] { color-scheme: dark; --fg: #fafaf9; --muted: #a8a29e; --card: #292524; --border: #44403c; }
html, body { margin: 0; padding: 0; background: var(--bg); color: var(--fg);
  font-family: ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; font-size: 14px; line-height: 1.6; }
`;function C(e,t){return[`<!doctype html><html data-theme="`+t+`"><head><meta charset="utf-8">`,`<meta http-equiv="Content-Security-Policy" content="${b}">`,`<style>${S}</style>`,`<script>${x}<\/script>`,`</head><body>`,e,`</body></html>`].join(`
`)}var w=a();function T(e){return e===`dark`?`dark`:e===`light`?`light`:typeof window<`u`&&window.matchMedia(`(prefers-color-scheme: dark)`).matches?`dark`:`light`}var E=80,D=800;function O({widgetId:e,html:t,title:r,headerAction:i}){let a=o(),d=T(f(e=>e.theme)),m=(0,p.useRef)(null),h=(0,p.useRef)([]),[g,_]=(0,p.useState)(null),[v,b]=(0,p.useState)(null),[x,S]=(0,p.useState)(160);(0,p.useEffect)(()=>{if(!e)return;let t=!0;return n.widgetsCustom.get(e).then(e=>t&&_({html:e.html,title:e.title})).catch(e=>t&&b(e instanceof Error?e.message:String(e))),()=>{t=!1}},[e]);let O=t??g?.html??null,k=(0,p.useMemo)(()=>O===null?null:C(O,d),[O]);(0,p.useEffect)(()=>{let e=e=>{let t=m.current;if(!t||e.source!==t.contentWindow)return;let n=e.data;n?.type===`duduclaw:resize`&&typeof n.height==`number`?S(Math.max(E,Math.min(D,Math.ceil(n.height)))):y(n,h.current).then(e=>{e&&t.contentWindow&&t.contentWindow.postMessage({type:`duduclaw:rpc:result`,...e},`*`)})};return window.addEventListener(`message`,e),()=>window.removeEventListener(`message`,e)},[]),(0,p.useEffect)(()=>{m.current?.contentWindow?.postMessage({type:`duduclaw:theme`,mode:d},`*`)},[d]);let A=r??g?.title;return(0,w.jsxs)(u,{className:`gap-0 py-0`,children:[(A||i)&&(0,w.jsxs)(l,{className:`pt-3 pb-2`,children:[(0,w.jsx)(c,{className:`truncate text-sm`,children:A}),i&&(0,w.jsx)(s,{children:i})]}),v?(0,w.jsx)(`p`,{className:`px-4 py-3 text-sm text-muted-foreground`,children:a.formatMessage({id:`widgets.frame.loadError`})}):k===null?(0,w.jsx)(`div`,{className:`h-24 animate-pulse`}):(0,w.jsx)(`iframe`,{ref:m,sandbox:`allow-scripts`,srcDoc:k,title:A??`custom widget`,className:`block w-full border-0`,style:{height:x}})]})}export{O as t};