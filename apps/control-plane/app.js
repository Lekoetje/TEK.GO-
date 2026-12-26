(() => {
  const $ = (id) => document.getElementById(id);
  const notice = (message, bad = false) => {
    $("notice").textContent = message;
    $("notice").style.borderColor = bad ? "#a64c5e" : "#314c69";
  };
  const show = (id, visible) => $(id).classList.toggle("hidden", !visible);
  const make = (tag, text) => { const node=document.createElement(tag); if(text!==undefined) node.textContent=String(text); return node; };
  const cfg = window.TEKGO_CONTROL_PLANE_CONFIG;
  if (!window.supabase?.createClient || !cfg?.url || !cfg?.publishableKey) {
    notice("Control-plane project URL and publishable key must be configured at deployment. No service-role key belongs in this app.", true);
    show("login", false);
    return;
  }
  const client = window.supabase.createClient(cfg.url, cfg.publishableKey, {
    auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true,storageKey:"tekgo-control-plane-auth"}
  });
  let pendingFactorId = null;
  let pendingChallengeId = null;
  let currentQuoteJob = null;

  async function checkMfaAndLoad() {
    const {data:level,error}=await client.auth.mfa.getAuthenticatorAssuranceLevel();
    if(error) throw error;
    if(level.currentLevel==="aal2"){show("mfa",false);show("login",false);show("dashboard",true);show("signOut",true);await refreshDashboard();return;}
    const {data:factors,error:factorError}=await client.auth.mfa.listFactors();
    if(factorError) throw factorError;
    const verified=(factors?.totp||[]).find(f=>f.status==="verified");
    if(verified){
      pendingFactorId=verified.id;
      const {data:challenge,error:challengeError}=await client.auth.mfa.challenge({factorId:pendingFactorId});
      if(challengeError) throw challengeError;
      pendingChallengeId=challenge.id;
      $("mfaInstructions").textContent="Enter the current code from your registered authenticator app.";
      $("qrArea").textContent="Authenticator factor registered.";
    } else {
      const {data:enrollment,error:enrollError}=await client.auth.mfa.enroll({factorType:"totp",friendlyName:"TEK.Go Platform Owner"});
      if(enrollError) throw enrollError;
      pendingFactorId=enrollment.id;
      const {data:challenge,error:challengeError}=await client.auth.mfa.challenge({factorId:pendingFactorId});
      if(challengeError) throw challengeError;
      pendingChallengeId=challenge.id;
      $("mfaInstructions").textContent="Add this TEK.Go platform-owner authenticator to your authenticator app, then enter its six-digit code.";
      $("qrArea").replaceChildren();
      const img=make("img");img.alt="Authenticator QR code";img.src=enrollment.totp.qr_code;img.style.maxWidth="190px";img.style.background="#fff";img.style.padding="8px";$("qrArea").append(img);
      const secret=make("p", "Manual setup secret: "+enrollment.totp.secret);secret.className="secret";$("qrArea").append(secret);
    }
    show("login",false);show("dashboard",false);show("mfa",true);show("signOut",true);
    notice("Password verified. Complete MFA to access platform operations.");
  }

  async function refreshDashboard() {
    const [releases,firms,pricing]=await Promise.all([
      client.rpc("owner_list_approved_releases"),
      client.rpc("owner_list_platform_firms"),
      client.rpc("owner_list_tenant_license_pricing")
    ]);
    if(releases.error) throw releases.error;
    if(firms.error) throw firms.error;
    if(pricing.error) throw pricing.error;
    const pricingByFirm=new Map((pricing.data||[]).map(item=>[item.firm_id,item]));
    const releaseSelect=$("release");releaseSelect.replaceChildren();
    if(!releases.data?.length){
      releaseSelect.append(make("option","No approved release available"));
      releaseSelect.value="";
      $("createFirm").disabled=true;
    }else{
      releaseSelect.append(make("option","Choose a release"));
      for(const r of releases.data){const o=make("option",r.template_version+" · "+r.minimum_platform_version);o.value=r.template_version;releaseSelect.append(o);}
      $("createFirm").disabled=false;
    }
    const body=$("firmsBody");body.replaceChildren();
    for(const row of firms.data||[]){
      const firm={...row,...(pricingByFirm.get(row.firm_id)||{})};
      const tr=make("tr");
      const name=make("td");name.append(make("strong",firm.name),make("div",firm.slug));tr.append(name);
      tr.append(make("td",firm.admin_email));
      const origin=make("td");origin.append(make("div",firm.canonical_origin||"Origin not set"),make("div",firm.origin_status||"Pending verification"));tr.append(origin);
      const tenant=make("td");tenant.append(make("div",firm.firm_status),make("div",firm.project_status||"Project not created"));tr.append(tenant);
      const job=make("td");job.append(make("div",firm.provisioning_state||"No job"),make("div",(firm.current_step||"")+" · attempts "+(firm.attempt_count??0)));tr.append(job);
      const quote=make("td");
      if(firm.cost_quote_amount===null||firm.cost_quote_amount===undefined){quote.append(make("div","Awaiting quote"));}
      else{
        quote.append(make("div",firm.cost_quote_amount+" "+firm.cost_quote_currency+" / "+firm.cost_quote_recurrence));
        quote.append(make("div",firm.cost_quote_reference||""));
        if(firm.cost_quote_expires_at)quote.append(make("div","Expires: "+new Date(firm.cost_quote_expires_at).toLocaleString()));
        quote.append(make("div",firm.cost_approved_at?"Approved":"Approval required"));
      }
      const quoteActions=make("div");quoteActions.className="actions";
      const setQuote=make("button","Set quote");setQuote.className="secondary";
      setQuote.addEventListener("click",()=>quoteForm(firm));quoteActions.append(setQuote);
      if(firm.cost_quote_amount>0&&!firm.cost_approved_at){
        const approve=make("button","Approve exact cost");
        approve.addEventListener("click",()=>approveQuote(firm));quoteActions.append(approve);
      }
      quote.append(quoteActions);tr.append(quote);
      const actions=make("td");const trial=make("button","Set pilot trial");trial.className="secondary";
      trial.addEventListener("click",()=>setTrial(firm.firm_id));actions.append(trial);
      const suspend=make("button",firm.firm_status==="suspended"?"Reactivate":"Suspend");suspend.className=firm.firm_status==="suspended"?"secondary":"danger";
      suspend.addEventListener("click",()=>setStatus(firm.firm_id,firm.firm_status==="suspended"?"active":"suspended"));actions.append(suspend);
      tr.append(actions);
      const licensePrice=make("td");
      if(firm.price_amount===null||firm.price_amount===undefined){
        licensePrice.append(make("div","Not set"));
      }else{
        licensePrice.append(make("div","ZAR "+Number(firm.price_amount).toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})));
        licensePrice.append(make("div",firm.billing_interval||"Interval not set"));
      }
      const setPrice=make("button","Set license price");setPrice.className="secondary";
      setPrice.addEventListener("click",()=>setLicensePrice(firm));licensePrice.append(setPrice);
      tr.append(licensePrice);body.append(tr);
    }
    notice("Control-plane data refreshed.");
  }

  async function quoteForm(firm){
    const amount=prompt("Infrastructure cost amount:",String(firm.cost_quote_amount??0));
    if(amount===null)return;
    if(amount.trim()===""||!Number.isFinite(Number(amount))||Number(amount)<0){notice("Enter a valid non-negative cost amount.",true);return;}
    const recurrence=(prompt("Cost recurrence: hourly or monthly",firm.cost_quote_recurrence||"monthly")||"").toLowerCase();
    if(!["hourly","monthly"].includes(recurrence)){notice("Recurrence must be hourly or monthly.",true);return;}
    if(Number(amount)===0&&!confirm("Confirm the upstream project quote is exactly zero "+recurrence+" cost?"))return;
    const currency=(prompt("Three-letter currency code:",firm.cost_quote_currency||"USD")||"").toUpperCase();
    if(!/^[A-Z]{3}$/.test(currency)){notice("Invalid currency code.",true);return;}
    const reference=prompt("Quote reference / source (no credentials):",firm.cost_quote_reference||"Supabase project cost quote");
    if(!reference)return;
    const expires=new Date(Date.now()+24*60*60*1000).toISOString();
    const {error}=await client.rpc("owner_set_provisioning_cost_quote",{p_job_id:firm.job_id,p_amount:Number(amount),p_currency:currency,p_recurrence:recurrence,p_reference:reference,p_expires_at:expires});
    if(error){notice(error.message,true);return;}
    await refreshDashboard();
  }
  async function approveQuote(firm){
    const ok=confirm("Approve exactly "+firm.cost_quote_amount+" "+firm.cost_quote_currency+" / "+firm.cost_quote_recurrence+" for "+firm.name+"? This authorizes infrastructure provisioning when all other checks pass.");
    if(!ok)return;
    const {error}=await client.rpc("owner_approve_provisioning_cost",{p_job_id:firm.job_id,p_amount:firm.cost_quote_amount,p_currency:firm.cost_quote_currency,p_recurrence:firm.cost_quote_recurrence});
    if(error){notice(error.message,true);return;}
    await refreshDashboard();
  }
  async function setTrial(firmId){
    const {error}=await client.rpc("owner_set_tenant_license",{p_firm_id:firmId,p_plan_code:"pilot",p_status:"trial",p_ends_at:null});
    if(error){notice(error.message,true);return;}await refreshDashboard();
  }
  async function setLicensePrice(firm){
    const raw=prompt("Customer license price in ZAR (leave blank to clear):",firm.price_amount===null||firm.price_amount===undefined?"":String(firm.price_amount));
    if(raw===null)return;
    let amount=null,interval=null;
    if(raw.trim()!==""){
      amount=Number(raw);
      if(!Number.isFinite(amount)||amount<0||amount>9999999999.99){notice("Enter a valid non-negative ZAR price.",true);return;}
      interval=(prompt("Billing interval: monthly, annual or one_time",firm.billing_interval||"monthly")||"").toLowerCase();
      if(!["monthly","annual","one_time"].includes(interval)){notice("Invalid billing interval.",true);return;}
    }
    const {error}=await client.rpc("owner_set_tenant_license_pricing",{p_firm_id:firm.firm_id,p_price_amount:amount,p_billing_interval:interval});
    if(error){notice(error.message,true);return;}
    await refreshDashboard();
  }
  async function setStatus(firmId,status){
    if(!confirm("Set firm status to "+status+"?"))return;
    const {error}=await client.rpc("owner_set_platform_firm_status",{p_firm_id:firmId,p_status:status});
    if(error){notice(error.message,true);return;}await refreshDashboard();
  }

  $("registerReleaseForm").addEventListener("submit",async e=>{
    e.preventDefault();
    const {error}=await client.rpc("owner_register_template_release",{
      p_template_version:$("releaseVersionInput").value.trim(),
      p_manifest_sha256:$("manifestSha").value.trim().toLowerCase(),
      p_minimum_platform_version:$("minimumPlatformVersion").value.trim(),
      p_bundle_key:$("bundleKey").value.trim(),
      p_bundle_sha256:$("bundleSha").value.trim().toLowerCase()
    });
    if(error){notice(error.message,true);return;}
    $("validationVersion").value=$("releaseVersionInput").value.trim();
    notice("Testing release registered. It cannot be used for firm provisioning until all validation suites pass and it is approved.");
    await refreshValidation();
  });
  async function refreshValidation(){
    const version=$("validationVersion").value.trim();if(!version){notice("Enter a template version.",true);return;}
    const {data,error}=await client.rpc("owner_list_release_validation",{p_template_version:version});
    if(error){notice(error.message,true);return;}
    const body=$("validationBody");body.replaceChildren();
    const required=["deno_unit","tenant_app_syntax","schema_sql","tenant_bootstrap","oauth_state","clean_supabase","auth_config","storage","edge_functions","backup_restore"];
    const latestBySuite=new Map();
    for(const result of data||[])if(!latestBySuite.has(result.test_suite))latestBySuite.set(result.test_suite,result);
    const passed=new Set([...latestBySuite.entries()].filter(([,result])=>result.result==="passed").map(([suite])=>suite));
    for(const suite of required){
      const latest=latestBySuite.get(suite);
      const row=make("tr");row.append(make("td",suite),make("td",latest?.result||"missing"));
      row.append(make("td",latest?.report_sha256||"—"),make("td",latest?new Date(latest.created_at).toLocaleString():"—"));body.append(row);
    }
    $("approveRelease").disabled=required.some(x=>!passed.has(x));
    notice("Latest validation results: "+passed.size+" of "+required.length+" required suites passed.");
  }
  $("refreshValidation").addEventListener("click",refreshValidation);
  $("approveRelease").addEventListener("click",async()=>{
    const version=$("validationVersion").value.trim();if(!version)return;
    if(!confirm("Approve immutable template release "+version+"? This makes it eligible for firm provisioning."))return;
    const {error}=await client.rpc("owner_approve_template_release",{p_template_version:version});
    if(error){notice(error.message,true);return;}
    notice("Template release approved.");await refreshDashboard();
  });

  $("loginForm").addEventListener("submit",async e=>{
    e.preventDefault();notice("Signing in…");
    const {error}=await client.auth.signInWithPassword({email:$("email").value,password:$("password").value});
    if(error){notice(error.message,true);return;}
    try{await checkMfaAndLoad();}catch(err){notice(err.message||"MFA verification required.",true);}
  });
  $("verifyMfa").addEventListener("click",async()=>{
    if(!pendingFactorId||!pendingChallengeId){notice("MFA challenge is not ready.",true);return;}
    const {error}=await client.auth.mfa.verify({factorId:pendingFactorId,challengeId:pendingChallengeId,code:$("mfaCode").value.trim()});
    if(error){notice(error.message,true);return;}
    try{await checkMfaAndLoad();}catch(err){notice(err.message||"MFA verification failed.",true);}
  });
  $("createFirmForm").addEventListener("submit",async e=>{
    e.preventDefault();
    const version=$("release").value;if(!version){notice("No approved template release is available.",true);return;}
    const {data,error}=await client.rpc("owner_create_firm_request",{
      p_name:$("firmName").value.trim(),p_slug:$("firmSlug").value.trim().toLowerCase(),
      p_admin_email:$("adminEmail").value.trim().toLowerCase(),p_region:$("region").value,
      p_template_version:version,p_canonical_origin:$("canonicalOrigin").value.trim().toLowerCase(),p_idempotency_key:crypto.randomUUID()
    });
    if(error){notice(error.message,true);return;}
    const request=Array.isArray(data)?data[0]:data;
    if(request?.verification_token&&request?.canonical_origin){const host=new URL(request.canonical_origin).host;alert("Add this DNS TXT record to verify the firm origin:\n\nName: _tekgo-verify."+host+"\nValue: "+request.verification_token+"\n\nDo not share the token outside the firm domain setup.");}
    notice("Provisioning request recorded. Verify the origin, assign a trial/license, and set the infrastructure cost quote. No project is created until all gates pass.");
    $("createFirmForm").reset();await refreshDashboard();
  });
  $("refresh").addEventListener("click",()=>refreshDashboard().catch(e=>notice(e.message,true)));
  $("signOut").addEventListener("click",async()=>{await client.auth.signOut();show("dashboard",false);show("mfa",false);show("login",true);show("signOut",false);notice("Signed out.");});

  client.auth.getSession().then(async({data,error})=>{
    if(error){notice(error.message,true);show("login",true);return;}
    if(data.session){try{await checkMfaAndLoad();}catch(e){notice(e.message,true);show("login",true);}}
    else{show("login",true);notice("Sign in with the registered platform-owner account.");}
  });
})();
