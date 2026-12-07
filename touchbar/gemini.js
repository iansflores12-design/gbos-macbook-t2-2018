(function(){
  const H='gbosTouchBarGemini';
  window[H]=window[H]||{};
  window[H].ask=async function(prompt){
    if(!prompt||!prompt.trim()) return {ok:false,error:'Prompt vacío'};
    const Bridge=window.gbosTouchBarGeminiBridge;
    if(Bridge&&Bridge.ask) return await Bridge.ask(prompt);
    return {ok:false,error:'Gemini bridge no disponible'};
  };
})();
