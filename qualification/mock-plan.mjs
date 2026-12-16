import assert from "node:assert/strict";
import {createHash,generateKeyPairSync,sign} from "node:crypto";
const {privateKey,publicKey}=generateKeyPairSync("rsa",{modulusLength:2048});
export function fakeProvider(state) {
  const encode = obj=>Buffer.from(JSON.stringify(obj)).toString("base64url");
  async function send(url,o) {
    assert.equal(o.redirect,"error");
    switch(url) {
      case "https://auth.openai.com/api/accounts/oauth/token": {
        const fresh=o.body.get("grant_type")==="authorization_code";
        if(fresh) {
          assert.equal(createHash("sha256").update(o.body.get("code_verifier")).digest("base64url"),state.params.get("code_challenge"));
          assert.equal(o.body.get("redirect_uri"),state.redirect || "http://127.0.0.1:3780/auth/callback");
        } else {
          state.refresh++;
          assert.equal(o.body.get("refresh_token"),"temporary-refresh");
        }
        if(state.expired)return Response.json({error:"invalid_grant"},{status:400});
        const data=encode({kid:"key",alg:"RS256"})+"."+encode({
          iss:"https://auth.openai.com",aud:state.aud??"issued",azp:state.azp,sub:state.sub,exp:Date.now()/1000+300,
          nonce:(!fresh && state.omitNonce)?undefined:state.badNonce?"bad":state.params.get("nonce")});
        const signature=sign("RSA-SHA256",Buffer.from(data),privateKey).toString("base64url");
        return Response.json({
          access_token:"temporary-access",refresh_token:fresh?"temporary-refresh":"rotated",
          id_token:(!fresh && state.omitID)?undefined:data+"."+(state.invalid?"bad":signature),token_type:"Bearer",expires_in:fresh?10:3600,
          scope:state.denied?"openid":state.params.get("scope"),
        });
      }
      case "https://auth.openai.com/.well-known/jwks.json":
        return Response.json({keys:[{...publicKey.export({format:"jwk"}),kid:"key"}]});
      case "https://api.openai.com/v1/models":
        return Response.json({models:[{slug:"hidden"},{slug:"eligible",display_name:"Example",visibility:"list"}]});
      case "https://api.openai.com/v1/responses": {
        state.calls++;
        assert.equal(o.headers.Authorization,"Bearer temporary-access");
        const req=JSON.parse(o.body);
        assert.equal(req.store,false);
        assert.equal(req.stream,true);
        assert.ok(Array.isArray(req.input));
        assert.equal(req.model,"eligible");
        if(state.streamError)return new Response("data: "+JSON.stringify({
          type:"response.failed",response:{error:{code:state.streamError}}
        })+"\n\n");
        if(state.limit)return new Response(null,{status:429});
        const event={type:"response.completed",response:{status:"completed",output:[
          {type:"message",role:"assistant",content:[{type:"output_text",text:"saved"}]}
        ]}};
        return new Response(state.cut?"data: [DONE]\n":"data: "+JSON.stringify(event)+"\r\n\r\n");
      }
      case "https://auth.openai.com/api/accounts/oauth/revoke":
        assert.equal(o.body.get("token"),state.refresh?"rotated":"temporary-refresh");
        return new Response(null,{status:state.offline?503:200});
      default:assert.fail("Unexpected network destination");
    }
  }
  return send;
}
