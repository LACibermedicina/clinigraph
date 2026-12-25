# Login com Google, Microsoft e Apple

A tela de login tem **Continuar com Google / Microsoft / Apple** e, abaixo, **e-mail ou usuário + senha**.
Cada botão só funciona depois que as chaves daquele provedor estiverem no `.env` (ou no segredo `CLINIGRAPH_ENV`).
Sem as chaves, o botão avisa que ainda não foi configurado.

**Quem pode entrar:** o provedor só confirma o e-mail da pessoa. Ela entra apenas se esse e-mail já estiver
cadastrado no CliniGraph. Para liberar alguém (sem criar senha):
```bash
clinigraph-admin user:convidar pessoa@exemplo.com pesquisador "Pesq. B2" "Grupo CliniGraph"
```
Quem tenta entrar sem cadastro vê: "O e-mail … ainda não tem acesso ao CliniGraph".

Endereço de retorno (o mesmo padrão nos três): `https://clinigraph.m3d.pro/api/auth/oauth/<provedor>/callback`

## Google
1. console.cloud.google.com → crie (ou escolha) um projeto → **APIs e serviços › Tela de consentimento OAuth**: tipo *Externo*, nome "CliniGraph", e-mail de suporte; escopos `openid` e `email`.
2. **Credenciais › Criar credenciais › ID do cliente OAuth** → *Aplicativo da Web*.
   Origem JavaScript: `https://clinigraph.m3d.pro` · URI de redirecionamento: `https://clinigraph.m3d.pro/api/auth/oauth/google/callback`.
3. Copie para o `.env`: `GOOGLE_CLIENT_ID` e `GOOGLE_CLIENT_SECRET`.
4. Enquanto a tela de consentimento estiver em *Teste*, só os usuários de teste cadastrados lá conseguem entrar; publique-a para liberar.

## Microsoft (contas pessoais e corporativas)
1. portal.azure.com → **Microsoft Entra ID › Registros de aplicativo › Novo registro**: nome "CliniGraph";
   tipos de conta: *Contas em qualquer diretório organizacional e contas Microsoft pessoais*;
   redirecionamento *Web*: `https://clinigraph.m3d.pro/api/auth/oauth/microsoft/callback`.
2. **Certificados e segredos › Novo segredo do cliente** → copie o **Valor** (aparece uma vez só).
3. `.env`: `MICROSOFT_CLIENT_ID` (= *ID do aplicativo (cliente)*), `MICROSOFT_CLIENT_SECRET` (= valor do segredo), `MICROSOFT_TENANT=common`
   (ou o ID de um locatário só, para aceitar apenas contas daquela organização).
4. O segredo expira (até 24 meses): anote a data e gere outro antes.
   O CliniGraph usa o nome de login da conta Microsoft (que exige domínio verificado), não o campo `email`, que pode ser forjado.

## Apple (exige conta paga do Apple Developer Program)
1. developer.apple.com › **Certificates, IDs & Profiles**:
   - **Identifiers › App IDs**: crie um App ID com *Sign in with Apple* ligado (ex.: `pro.m3d.clinigraph.app`).
   - **Identifiers › Services IDs**: crie `pro.m3d.clinigraph` (este é o `APPLE_CLIENT_ID`), ligue *Sign in with Apple* → *Configure*:
     domínio `clinigraph.m3d.pro`, Return URL `https://clinigraph.m3d.pro/api/auth/oauth/apple/callback`.
   - **Keys**: crie uma chave com *Sign in with Apple*, baixe o `.p8` (uma vez só) e anote o *Key ID*.
2. `.env`: `APPLE_CLIENT_ID`, `APPLE_TEAM_ID` (canto superior direito da conta), `APPLE_KEY_ID` e `APPLE_PRIVATE_KEY`
   (conteúdo do `.p8` numa linha: `awk 'NF{printf "%s\\n",$0}' AuthKey_XXXX.p8`).
3. A pessoa pode escolher "ocultar meu e-mail": aí a Apple entrega um endereço `@privaterelay.appleid.com`, que precisa
   ser o convidado. Para quem usa esse recurso, prefira convidar e pedir login com Google, Microsoft ou senha.

## Depois de preencher as chaves
Na VPS: `systemctl restart clinigraph` (ou publique pelo GitHub com o segredo `CLINIGRAPH_ENV`).
Os botões configurados passam a abrir a página do provedor. As marcas oficiais (logotipos) de cada provedor não vêm no
CliniGraph; as diretrizes de marca de Google e Apple pedem os botões oficiais: se quiser usá-los, baixe-os dos sites
de cada empresa e troque os botões de texto.
