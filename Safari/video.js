(() => {
 if (window !== top || location.protocol !== 'https:') return;
 const youtube = location.hostname === 'www.youtube.com';
 if (!youtube && location.hostname !== 'www.netflix.com') return;
 let current, source, id, selected, focusAtClick;
 // A user click disambiguates multiple visible players.
 document.addEventListener('click', e => {
   if (!e.isTrusted) return;
   const rects = [...document.querySelectorAll('video')].filter(v => {
     const r = v.getBoundingClientRect();
     return e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
   });
   focusAtClick=document.activeElement;
   selected = rects.length === 1 ? rects[0] : null;
 },true);
 safari.self.addEventListener('message', async e => {
   if (e.name !== 'control') return;
   const {nonce, expected, delta, precise, toggle, until} = e.message;
   const reply = value => safari.extension.dispatchMessage('reply',{nonce,value});
   const focused = () => {
     const el=document.activeElement;
     return !document.hidden && document.hasFocus() && el && !el.isContentEditable &&
       !el.closest('input,textarea,select,[role=textbox],[role=searchbox],[contenteditable=true]');
   };
   if (!focused() || Date.now()>until) return reply('');
   const candidates=[...document.querySelectorAll('video')].filter(v =>
     v.clientWidth>120 && v.clientHeight>80 && v.readyState>=2 && v.getClientRects().length);
   const v=candidates.length===1 ? candidates[0] : candidates.find(x=>x===selected);
   if (!v || !Number.isFinite(v.duration) || !v.seekable.length ||
       document.querySelector('.ad-showing,.ad-interrupting,[data-uia="ad-countdown"]') ||
       !(youtube ? location.pathname==='/watch' : location.pathname.startsWith('/watch/'))) return reply('');
   const src=location.href+'|'+v.currentSrc;
   if (current!==v || source!==src) {current=v;source=src;id=crypto.randomUUID();}
   if (expected && (expected!==id || selected!==v)) return reply('');
   if (selected!==v || (document.activeElement!==focusAtClick && document.activeElement!==v)) return reply('');
   let key='';
   if (toggle) key=youtube?'k':'space';
   else if (delta) {
     if (precise) {
       if (!v.paused) v.pause();
       if (!v.paused) return reply('');
       if (youtube) key=delta>0?'period':'comma';
       else {
         const target=v.currentTime+delta;
         if (![...Array(v.seekable.length).keys()].some(i=>v.seekable.start(i)<=target && target<=v.seekable.end(i))) return reply('coarse');
         try {
           v.currentTime=target;
           await new Promise(resolve=>{v.addEventListener('seeked',resolve,{once:true});setTimeout(resolve,400);});
           if (!focused() || current!==v || location.href+"|"+v.currentSrc!==src) return reply('');
           if (!v.paused || v.seeking || Math.abs(v.currentTime-target)>0.35) return reply('coarse');
         } catch { return reply('coarse'); }
       }
     } else key=youtube?(delta>0?'l':'j'):(delta>0?'right':'left');
   }
   reply([youtube?'YouTube':'Netflix',id,key].join('|'));
 });
})();
