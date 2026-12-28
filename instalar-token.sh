#!/bin/bash
#
# Instala no Mac o SafeSign, programa que faz funcionar o token G&D (StarSign)
# usado em certificados digitais A3. Baixa direto da G+D e confere a assinatura.
#
#   ./instalar-token.sh               instala ou atualiza
#   ./instalar-token.sh diagnostico   confere cada etapa, sem alterar nada
#   ./instalar-token.sh desinstalar   remove o SafeSign
#   ./instalar-token.sh ajuda         mostra as opções

# Sem pipefail: "grep -q" fecha o pipe cedo e faria uma busca bem-sucedida parecer falha.
set -u

SITE="https://safesign.gdamericadosul.com.br"
# Usado quando a página da G+D não responde.
ARQUIVO_CONHECIDO="content/SafeSign IC Standard MacOS macos 4.8.0.0-AET.000.zip"

EQUIPE_AET="9UT52UVZVY"          # A.E.T. Europe, fabricante do SafeSign
ID_APP="com.aeteurope.tokenadmin"
ID_EXTENSAO="com.aeteurope.tokenadmin.aetsce"
USB_GD=4185                      # 0x1059, Giesecke & Devrient

# O SafeSign procura as próprias bibliotecas neste caminho; em outra pasta, não abre.
DESTINO="/Applications"
APP="$DESTINO/tokenadmin.app"
CACHE="$HOME/Library/Caches/mac-token-gd"
AJUSTES="$HOME/Library/Application Support/safesign"
ALTERNATIVA="Se preferir, baixe pelo navegador em $SITE/Mac, digite
./instalar-token.sh --arquivo e arraste o arquivo baixado para o Terminal."

ACAO="instalar"
ARQUIVO=""
ACEITO=0
REINSTALAR=0

TMP=""
MONTADO=""
ANTERIOR=""
PID_CURL=""


# --- Mensagens ---------------------------------------------------------------

if [ -t 1 ]; then
    N=$'\033[1m'; VERDE=$'\033[32m'; AMARELO=$'\033[33m'; VERMELHO=$'\033[31m'; Z=$'\033[0m'
else
    N=""; VERDE=""; AMARELO=""; VERMELHO=""; Z=""
fi

etapa() { printf '\n%s%s%s\n' "$N" "$*" "$Z"; }
ok()    { printf '  %s✓%s %s\n' "$VERDE" "$Z" "$*"; }
aviso() { printf '  %s!%s %s\n' "$AMARELO" "$Z" "$*"; }
falta() { printf '  %s✗%s %s\n' "$VERMELHO" "$Z" "$*"; }
erro()  { printf '\n%sErro:%s %s\n' "$VERMELHO" "$Z" "$*" >&2; exit 1; }

ajuda() {
    cat <<'FIM'
Uso: ./instalar-token.sh [ação] [opções]

Ações
  instalar        instala ou atualiza o SafeSign (padrão)
  diagnostico     confere cada etapa, sem alterar nada
  desinstalar     remove o SafeSign
  ajuda           mostra este texto

Opções de instalar
  --arquivo X.zip     usa um pacote já baixado do site da G+D
  --aceito-licenca    declara que você leu e aceita a licença do SafeSign
  --reinstalar        instala de novo, mesmo que a versão seja a mesma
FIM
}

tem_terminal() { ( : < /dev/tty ) 2>/dev/null; }

perguntar() {
    local resposta=""
    printf '  %s ' "$1" > /dev/tty
    IFS= read -r resposta < /dev/tty || return 1
    printf '%s' "$resposta" | tr '[:upper:]' '[:lower:]'
}


# --- Limpeza -----------------------------------------------------------------

limpar() {
    [ -n "$PID_CURL" ] && kill "$PID_CURL" 2>/dev/null
    [ -n "$MONTADO" ] && hdiutil detach "$MONTADO" -quiet -force 2>/dev/null
    # Instalação interrompida no meio da troca: volta a versão que estava lá.
    if [ -n "$ANTERIOR" ] && [ -d "$ANTERIOR" ] && [ ! -d "$APP" ]; then
        if ! como_admin mv "$ANTERIOR" "$APP"; then
            aviso "A versão anterior ficou guardada em $ANTERIOR"
            return
        fi
    fi
    [ -n "$TMP" ] && rm -rf "$TMP"
}
trap limpar EXIT
trap 'exit 130' INT TERM

# Um administrador grava em /Applications sem senha. O sudo é a segunda tentativa, para
# quando a cópia que está lá pertence a outro usuário.
como_admin() {
    "$@" 2>/dev/null && return
    echo "  O macOS precisa da sua senha para alterar $APP."
    sudo "$@"
}

exigir_administrador() {
    [ -w "$DESTINO" ] || erro "é preciso rodar numa conta de administrador do Mac.
Para instalar, rode depois também na sua conta, para ativar."
}


# --- Consultas ---------------------------------------------------------------

versao_do_app() {
    plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist" 2>/dev/null
}

id_do_app() {
    plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null
}

mais_nova() {
    [ "$1" != "$2" ] && [ "$(printf '%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$1" ]
}

assinatura_valida() {
    codesign --verify --deep --strict \
        -R="anchor apple generic and certificate leaf[subject.OU] = \"$EQUIPE_AET\"" \
        "$1" 2>/dev/null
}

# Pergunta à Apple pelo codesign, porque o spctl também rejeita apps verificados quando o
# Mac está ajustado para aceitar só a App Store.
notarizado() {
    codesign --verify --check-notarization -R="notarized" "$1" 2>/dev/null
}

extensao_registrada() {
    pluginkit -m -p com.apple.ctk-tokens 2>/dev/null | grep -qF "$ID_EXTENSAO"
}

usb_conectado() {
    ioreg -p IOUSB -l -w0 2>/dev/null | grep -Eq "\"idVendor\" = $USB_GD\$"
}

leitor_reconhecido() {
    system_profiler SPSmartCardsDataType 2>/dev/null |
        awk '/^ *Readers:/ {l=1; next} /^ *Reader Drivers:/ {l=0} l' |
        grep -Eiq 'giesecke|star ?sign|g\+d|g&d'
}

token_visivel() {
    security list-smartcards 2>/dev/null | grep -qF "$ID_EXTENSAO"
}

ativado() { extensao_registrada && [ -s "$AJUSTES/registry" ]; }

safesign_aberto() { pgrep -u "$UID" -x tokenadmin >/dev/null; }

macos_compativel() {
    local maior menor
    IFS=. read -r maior menor _ <<< "$(sw_vers -productVersion)"
    [ "$maior" -gt 12 ] || { [ "$maior" -eq 12 ] && [ "${menor:-0}" -ge 6 ]; }
}


# --- Download ----------------------------------------------------------------

# A página lista um pacote por faixa de macOS. Interessa o de "12.6 ou mais recentes".
endereco_do_pacote() {
    local caminho
    caminho=$(curl -fsSL --proto "=https" --retry 3 --connect-timeout 10 --max-time 30 "$SITE/Mac" 2>/dev/null |
        awk '/12\.6 ou [Mm]ais/ {achou=1} achou && /href="/ {print; exit}' |
        sed -E 's/.*href="([^"]+)".*/\1/')
    [[ "$caminho" =~ ^content/[A-Za-z0-9\ ._-]+\.zip$ ]] || caminho="$ARQUIVO_CONHECIDO"
    printf '%s/%s' "$SITE" "${caminho// /%20}"
}

tamanho_remoto() {
    curl -fsSIL --proto "=https" --retry 3 --connect-timeout 10 --max-time 30 "$1" 2>/dev/null |
        tr -d '\r' | awk 'tolower($1) == "content-length:" {t=$2} END {print t}'
}

tamanho_local() { stat -f %z "$1" 2>/dev/null || echo 0; }

mostrar_progresso() {
    [ -t 1 ] && printf '\r  %d de %d MB (%d%%) ' \
        $(($1 / 1000000)) $(($2 / 1000000)) $(($1 * 100 / $2))
}

# O servidor da G+D costuma travar ou derrubar a conexão a cada poucos MB.
# Conexão parada é abandonada, e a seguinte continua de onde ela parou.
baixar() {
    local url=$1 destino=$2 total antes agora resultado sem_avanco=0
    local parcial="$destino.parcial"

    total=$(tamanho_remoto "$url")
    case "$total" in
        ''|*[!0-9]*|0) erro "o site da G+D não respondeu. Tente de novo daqui a pouco.
$ALTERNATIVA" ;;
    esac
    [ "$(tamanho_local "$parcial")" -gt "$total" ] && rm -f "$parcial"

    agora=$(tamanho_local "$parcial")
    while [ "$agora" -lt "$total" ]; do
        antes=$agora
        curl -fsL --proto "=https" --http1.1 -C - --connect-timeout 10 \
            --speed-limit 20000 --speed-time 6 -o "$parcial" "$url" &
        PID_CURL=$!
        while kill -0 "$PID_CURL" 2>/dev/null; do
            mostrar_progresso "$(tamanho_local "$parcial")" "$total"
            sleep 1
        done
        wait "$PID_CURL" 2>/dev/null
        resultado=$?
        PID_CURL=""
        [ "$resultado" -eq 23 ] && erro "não consegui gravar o arquivo. Veja se há espaço no disco."

        agora=$(tamanho_local "$parcial")
        if [ "$agora" -gt "$antes" ]; then
            sem_avanco=0
        else
            sem_avanco=$((sem_avanco + 1))
            [ "$sem_avanco" -ge 15 ] && erro "o download parou de avançar.
Rode de novo para continuar de onde parou.
$ALTERNATIVA"
            sleep 2
        fi
    done
    mostrar_progresso "$agora" "$total"
    [ -t 1 ] && printf '\r\033[K'
    mv "$parcial" "$destino" || erro "não consegui gravar em $CACHE."
}


# --- Licença e imagem de disco -----------------------------------------------

# A licença vem embutida na imagem, em inglês e em português.
extrair_licenca() {
    local imagem=$1 saida=$2 i=0 nome
    hdiutil udifderez -xml "$imagem" > "$TMP/licenca.plist" 2>/dev/null || return 1
    while nome=$(plutil -extract "RTF .$i.Name" raw -o - "$TMP/licenca.plist" 2>/dev/null); do
        case "$nome" in
            *Portuguese*)
                plutil -extract "RTF .$i.Data" raw -o - "$TMP/licenca.plist" |
                    base64 -D > "$TMP/licenca.rtf"
                textutil -convert txt "$TMP/licenca.rtf" -output "$saida" 2>/dev/null
                [ -s "$saida" ]
                return ;;
        esac
        i=$((i + 1))
    done
    return 1
}

pedir_aceite() {
    local licenca="$TMP/licenca.txt" resposta
    [ "$ACEITO" -eq 1 ] && { ok "Licença aceita pela opção --aceito-licenca"; return; }
    tem_terminal || erro "sem terminal para mostrar a licença. Use --aceito-licenca se já a leu e aceita."
    extrair_licenca "$1" "$licenca" ||
        erro "não consegui ler a licença do pacote. Abra-o pelo Finder para lê-la e, se aceitar, use --aceito-licenca."

    echo "  O SafeSign é da A.E.T. Europe e tem licença própria."
    while :; do
        resposta=$(perguntar "Aceita a licença? [s] sim  [n] não  [l] ler:") || exit 1
        case "$resposta" in
            s|sim) return ;;
            n|nao|não) echo "  Nada foi instalado."; exit 0 ;;
            l|ler) less "$licenca" < /dev/tty > /dev/tty ;;
        esac
    done
}

montar() {
    MONTADO="$TMP/imagem"
    mkdir "$MONTADO"
    # Só chega aqui depois do aceite; o "Y" responde à mesma pergunta feita pelo hdiutil.
    printf 'Y\n' | PAGER="cat" hdiutil attach -nobrowse -readonly -noautoopen \
        -mountpoint "$MONTADO" "$1" >/dev/null 2>&1 ||
        erro "não consegui abrir a imagem de disco."
}

# Recebe um app já conferido, dentro da pasta temporária.
trocar_app() {
    if [ -d "$APP" ]; then
        ANTERIOR="$TMP/anterior.app"
        como_admin mv "$APP" "$ANTERIOR" || erro "não consegui substituir a versão anterior."
    fi
    mv "$1" "$APP" || erro "não consegui gravar em $DESTINO."
    if [ -n "$ANTERIOR" ]; then
        como_admin rm -rf "$ANTERIOR" || aviso "Não consegui apagar a versão anterior, em $ANTERIOR"
        ANTERIOR=""
    fi
}


# --- Ações -------------------------------------------------------------------

fechar_safesign() {
    # Repete o pedido porque o app ignora o que chega enquanto ainda está abrindo.
    for _ in $(seq 1 10); do
        safesign_aberto || return 0
        osascript -e "tell application id \"$ID_APP\" to quit" >/dev/null 2>&1
        sleep 1
    done
    safesign_aberto || return 0
    erro "feche o programa tokenadmin e rode de novo."
}

instalar() {
    local pacote url imagem novo versao atual=""

    etapa "Sistema"
    macos_compativel || erro "este instalador atende o macOS 12.6 ou mais recente.
Para sistemas anteriores, veja $SITE/Mac"
    ok "macOS $(sw_vers -productVersion), $(uname -m)"
    if [ -d "$APP" ]; then
        [ "$(id_do_app "$APP")" = "$ID_APP" ] || erro "$APP existe, mas não é o SafeSign."
        atual=$(versao_do_app "$APP")
        ok "SafeSign $atual já instalado"
        # Conta comum: o administrador já instalou e falta só ativar nesta conta.
        [ -w "$DESTINO" ] || [ "$REINSTALAR" -eq 1 ] || { ativar; return; }
    fi
    exigir_administrador

    # No mesmo volume de /Applications, para a troca do app ser instantânea.
    TMP=$(mktemp -d /private/tmp/token-gd.XXXXXX) || erro "não consegui criar a pasta temporária."

    etapa "Pacote"
    if [ -n "$ARQUIVO" ]; then
        [ -f "$ARQUIVO" ] || erro "arquivo não encontrado: $ARQUIVO"
        pacote=$ARQUIVO
    else
        url=$(endereco_do_pacote)
        mkdir -p "$CACHE" || erro "não consegui criar $CACHE."
        pacote="$CACHE/$(basename "${url//%20/-}")"
        if [ ! -f "$pacote" ]; then
            echo "  Baixando do site da G+D. O servidor é lento: conte uns 10 minutos."
            baixar "$url" "$pacote"
        fi
    fi
    unzip -tq "$pacote" >/dev/null 2>&1 || {
        [ -z "$ARQUIVO" ] && rm -f "$pacote"
        erro "o pacote está corrompido. Baixe de novo."
    }
    unzip -oq "$pacote" -d "$TMP/pacote" || erro "não consegui descompactar o pacote."
    imagem=$(find "$TMP/pacote" -type f -name '*.dmg' ! -name '._*' | head -1)
    [ -n "$imagem" ] || erro "o pacote não contém uma imagem de disco."
    ok "$(basename "$imagem")"

    etapa "Licença"
    pedir_aceite "$imagem"

    etapa "Conferência"
    montar "$imagem"
    novo="$MONTADO/tokenadmin.app"
    [ "$(id_do_app "$novo")" = "$ID_APP" ] || erro "o pacote não contém o SafeSign."
    assinatura_valida "$novo" || erro "a assinatura do pacote não é da A.E.T. Europe. Nada foi instalado."
    ok "Assinado pela A.E.T. Europe"
    notarizado "$novo" || erro "a Apple não confirmou a notarização. Confira a internet e tente de novo."
    ok "Verificado pela Apple"
    versao=$(versao_do_app "$novo")

    etapa "Instalação"
    if [ "$REINSTALAR" -eq 0 ] && assinatura_valida "$APP" && ! mais_nova "$versao" "$atual"; then
        ok "A versão $atual já está em dia"
        versao=$atual
    else
        fechar_safesign
        ditto "$novo" "$TMP/tokenadmin.app" || erro "não consegui copiar o SafeSign. Veja se há espaço no disco."
        assinatura_valida "$TMP/tokenadmin.app" || erro "a cópia do SafeSign saiu com defeito. Tente de novo."
        trocar_app "$TMP/tokenadmin.app"
        ok "SafeSign $versao em $APP"
    fi
    hdiutil detach "$MONTADO" -quiet 2>/dev/null && MONTADO=""
    [ -z "$ARQUIVO" ] && rm -rf "$CACHE"

    if [ -n "$atual" ] && [ "$atual" != "$versao" ]; then
        aviso "Você atualizou da versão $atual. Se o token falhar, reinicie o Mac."
    fi
    ativar
}

# Na primeira abertura, o SafeSign grava os ajustes do usuário e o macOS registra a
# extensão que leva o token ao Safari e ao Chrome.
ativar() {
    etapa "Ativação"
    if ! ativado; then
        open -g "$APP" || erro "o macOS não abriu o SafeSign."
        for _ in $(seq 1 20); do ativado && break; sleep 1; done
        fechar_safesign
    fi
    if extensao_registrada; then
        ok "Extensão registrada no macOS"
    else
        aviso "O macOS ainda não registrou a extensão. Reinicie o Mac e rode ./instalar-token.sh diagnostico"
        return
    fi

    tem_terminal || return 0
    if [ "$(perguntar "Conecte o token e tecle Enter, ou digite p para pular:")" = "p" ]; then
        aviso "Quando tiver o token, conecte-o e rode ./instalar-token.sh diagnostico"
        return
    fi
    echo "  Esperando o macOS reconhecer o token..."
    for _ in $(seq 1 20); do token_visivel && break; sleep 1; done
    diagnosticar
}

diagnosticar() {
    local problemas=0

    etapa "Diagnóstico"
    ok "macOS $(sw_vers -productVersion), $(uname -m)"

    if [ ! -d "$APP" ]; then
        falta "SafeSign não instalado. Rode ./instalar-token.sh"
        return 1
    fi
    if assinatura_valida "$APP"; then
        ok "SafeSign $(versao_do_app "$APP"), assinatura válida"
    else
        falta "SafeSign alterado ou incompleto. Rode ./instalar-token.sh --reinstalar"
        problemas=1
    fi

    if extensao_registrada; then
        ok "Extensão registrada no macOS"
    else
        falta "Extensão não registrada. Abra o tokenadmin uma vez; se não bastar, reinicie o Mac"
        problemas=1
    fi

    if ! usb_conectado; then
        falta "Nenhum token G&D na porta USB. Conecte direto no Mac, sem hub"
        return 1
    fi
    ok "Token G&D conectado"

    if leitor_reconhecido; then
        ok "Token reconhecido como leitor"
    else
        falta "O macOS vê o USB, mas não o leitor. Tire o token e coloque de novo"
        problemas=1
    fi

    if token_visivel; then
        ok "Token disponível para os navegadores"
    else
        falta "O token não chegou aos aplicativos. Tire e coloque de novo; se não bastar, reinicie o Mac.
    Um token sem certificado gravado também para aqui"
        problemas=1
    fi

    safesign_aberto && aviso "Feche o tokenadmin: aberto, ele atrapalha os outros programas"
    return "$problemas"
}

desinstalar() {
    etapa "Desinstalação"
    [ -d "$APP" ] || { ok "O SafeSign não está instalado"; return; }
    [ "$(id_do_app "$APP")" = "$ID_APP" ] || erro "$APP não é o SafeSign. Nada foi removido."
    exigir_administrador
    tem_terminal || erro "a desinstalação precisa de um terminal para confirmar."
    case "$(perguntar "Remover o SafeSign $(versao_do_app "$APP")? [s/n]")" in
        s|sim) ;;
        *) echo "  Nada foi removido."; return ;;
    esac
    fechar_safesign
    como_admin rm -rf "$APP" || erro "não consegui remover $APP."
    rm -rf "$CACHE" "$AJUSTES" || aviso "Não consegui apagar $AJUSTES"
    ok "SafeSign removido. O certificado continua no token"
}


# --- Início ------------------------------------------------------------------

principal() {
    while [ $# -gt 0 ]; do
        case "$1" in
            instalar|desinstalar) ACAO=$1 ;;
            diagnostico|diagnóstico) ACAO="diagnosticar" ;;
            ajuda|-h|--help) ajuda; exit 0 ;;
            --arquivo) [ $# -ge 2 ] || erro "faltou o caminho depois de --arquivo."; ARQUIVO=$2; shift ;;
            --aceito-licenca) ACEITO=1 ;;
            --reinstalar) REINSTALAR=1 ;;
            *) erro "opção desconhecida: $1. Veja ./instalar-token.sh ajuda" ;;
        esac
        shift
    done

    [ "$(uname)" = "Darwin" ] || erro "este instalador é só para macOS."
    [ "$(id -u)" -ne 0 ] || erro "rode sem sudo. A senha é pedida só se for necessária."
    "$ACAO"
}

principal "$@"
