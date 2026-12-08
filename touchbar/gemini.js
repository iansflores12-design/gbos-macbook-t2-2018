(function(){
  const H='gbosTouchBarGemini';
  window[H]=window[H]||{};
  function bridge(){
    return window.gbosHostBridge||window.gbosTouchBarGeminiBridge||null;
  }
  /* Pregunta puntual (bloquea la página hasta que responde). */
  window[H].ask=async function(prompt){
    if(!prompt||!prompt.trim()) return {ok:false,error:'Prompt vacío'};
    const B=bridge();
    if(B&&B.ask) return await B.ask(prompt);
    return {ok:false,error:'Gemini bridge no disponible'};
  };
  /* Panel nativo con entrada, acciones y respuesta. */
  window[H].open=function(){
    const B=bridge();
    if(B&&B.gemini){ try{ B.gemini(); return true; }catch(_){} }
    return false;
  };
})();
