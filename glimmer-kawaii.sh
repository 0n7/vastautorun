#!/usr/bin/env bash
# Glimmer NVFP4 | Siphon 0.3.1 | Vast.ai Ubuntu | RTX 5090 | Kawaii TUI
# bash glimmer-kawaii.sh [--ip EXTERNAL_IPV4 --port MAPPED_PORT]
# The server listens on 10100/tcp (HTTP bearer authentication, no encryption).
# Use the external port mapped to 10100/tcp in the Vast dashboard.
set -Eeuo pipefail
umask 077
unset PYTHONHOME PYTHONPATH
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
if [[ ${1:-} == demo || ${1:-} == preview || ${1:-} == --help ]]; then
  work=$(mktemp -d)
  trap 'rm -f "$work/manager.py" "$work/manager.tmp"; rmdir "$work"' EXIT
else
  [[ $EUID == 0 ]] || { echo 'Запустите от root на Ubuntu Server'; exit 1; }
  work=/workspace/siphon-uncensored/aurora
  install -d -m 700 "$work"
  exec 8>"$work/bootstrap.lock"
  flock -n 8 || { echo 'Установка уже выполняется'; exit 1; }
  if [[ ! -x /usr/bin/python3 ]]; then
    (umask 022; apt-get update; apt-get install -y python3)
  fi
fi
cat > "$work/manager.tmp" <<'__SIPHON_PYTHON__'
#!/usr/bin/python3
# Muse Glimmer · Siphon · Linux / Vast.ai
import tarfile, argparse, asyncio, contextlib, datetime, fcntl, hashlib, hmac, ipaddress
import json, os, re, secrets, shutil, signal, socket, subprocess as sp, sys, tempfile
import threading, time, urllib.error, urllib.request
from pathlib import Path

os.umask(0o077)
CTL=Path(__file__).resolve().parent
D=CTL.parent
os.chdir(D)
BIN=D/'engine/target/release/siphon'
ENGINE_REV='22976f2d8b69'
MODEL='Muse-Glimmer-1.5-30B-Uncensored-NVFP4'
DRAFT='Muse-Glimmer-1.5-30B-NVFP4-assistant'
ID='muse-glimmer-1.5-30b'
LOCAL=18080
PUBLIC=10100
PYTHON=CTL/'venv/bin/python'
STATE=CTL/'endpoint.json'
LOG=CTL/'install.log'
ENGINE_LOG=CTL/'siphon.log'
GW_LOG=CTL/'gateway.log'
LAUNCH=Path('/usr/local/bin/siphonctl')
TTY=sys.stdout.isatty() and os.getenv('TERM')!='dumb'
def color(s,c='81'):
    return f'\033[38;5;{c}m{s}\033[0m' if TTY and not os.getenv('NO_COLOR') else str(s)
def say(s,c='81'):
    print('  '+color(s,c),flush=True)
def header():
    palette=('87','81','75','69','105','141','177','213')
    def gradient(line):
        return ''.join(color(ch,palette[min(7,i*8//len(line))]) for i,ch in enumerate(line))
    print()
    if TTY and shutil.get_terminal_size().columns>=55:
        for row in ('  █▀▀  █    █  █▀▄▀█  █▀▄▀█  █▀▀  █▀█      ◢◤',
                    '  █▄█  █▄▄  █  █ ▀ █  █ ▀ █  ██▄  █▀▄    ◢◤  '):
            print(gradient(row),flush=True)
            time.sleep(.075)
        for i in range(0,49,2):
            print('\r  '+gradient('━'*i+'✦'+' '*(48-i)),end='',flush=True)
            time.sleep(.018)
        print()
    say('S I P H O N    /    G L I M M E R    ·    0.3.1','87')
    say('30B   UNCENSORED    ·    NVFP4    ·    DFLASH-2','213')
    say('RTX 5090    ·    '+describe(config()),'147')
    print()
def fail(s):
    raise RuntimeError(s)
def write(path,data,mode=0o600):
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False,mode='w') as w:
        w.write(data)
        w.flush()
        os.fsync(w.fileno())
        os.fchmod(w.fileno(),mode)
    os.replace(w.name,path)
def tail(path,n=10):
    if path.exists():
        with path.open('rb') as f:
            f.seek(max(0,path.stat().st_size-8192))
            return '\n'.join(f.read().decode(errors='replace').splitlines()[-n:])
    return ''
@contextlib.contextmanager
def step(name,i=0,total=8):
    start=time.monotonic()
    done=threading.Event()
    prefix=f'{i:02}/{total:02}  ' if i else ''
    def spin():
        idx=0
        while not done.is_set():
            t=int(time.monotonic()-start)
            frame='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'[idx%10]
            detail=''
            if i==5 and (CTL/'transfer').exists():
                try:
                    d=json.loads((CTL/'transfer').read_text())
                    total_bytes=d['bytes']
                    current=d.get('verified',0)
                    if d['mode']=='веса':
                        root=D/d['folder']
                        current=sum(f.stat().st_size for f in [*root.glob('model*.safetensors'),*root.glob('.cache/huggingface/download/*.incomplete')] if f.is_file())
                    units=min(16,int(16*current/total_bytes))
                    detail=color('  '+'━'*units,'87')+color('┄'*(16-units),'60')+color(f" {d['label']} · {d['mode']} {current/2**30:.1f}/{total_bytes/2**30:.1f} GiB",'147')
                except (OSError,ValueError,ZeroDivisionError):pass
            line=name if not detail else 'Веса'
            width=shutil.get_terminal_size().columns
            if width<74:detail=''
            if len(line)>width-23:line=line[:max(6,width-24)]+'…'
            print('\r\033[K  '+color(frame,('87','81','75','141','213','207','213','141','75','81')[idx%10])+'  '+color(prefix,'147')+line+detail+color(f'   {t//60:02}:{t%60:02}','110'),end='',flush=True)
            idx+=1
            done.wait(.09)
    if TTY:
        th=threading.Thread(target=spin,daemon=True)
        th.start()
    else: say('◇  '+prefix+name)
    ok=False
    try:
        yield
        ok=True
    finally:
        done.set()
        if TTY:
            th.join()
            print('\r\033[K',end='')
        say(('✓  ' if ok else '×  ')+prefix+name+f'   {time.monotonic()-start:.1f} s','121' if ok else '203')
def command(args,**kw):
    return sp.check_output([str(a) for a in args],text=True,**kw).strip()
def run(*args,**kw):
    with LOG.open('a') as out:
        print(datetime.datetime.now().isoformat(timespec='seconds'),Path(str(args[0])).name,flush=True,file=out)
        rc=sp.call([str(a) for a in args],stdout=out,stderr=sp.STDOUT,stdin=sp.DEVNULL,**kw)
    if rc: fail(f'{args[0]} завершился с кодом {rc}. Журнал {LOG}\n'+tail(LOG))
def system_env():
    env=os.environ.copy()
    for k in ('PYTHONHOME','PYTHONPATH','VIRTUAL_ENV','CONDA_PREFIX','RUSTC_WRAPPER','RUSTUP_TOOLCHAIN'):
        env.pop(k,None)
    env.update(CARGO_HOME=str(D/'cargo'),RUSTUP_HOME=str(D/'rustup'),PIXI_HOME=str(D/'pixi'),
               PIXI_NO_PATH_UPDATE='1',CARGO_BUILD_JOBS=str(min(6,len(os.sched_getaffinity(0)))),
               HF_HOME=str(D/'hf'),HF_HUB_DOWNLOAD_TIMEOUT='120',HF_HUB_ETAG_TIMEOUT='30',
               PIP_DISABLE_PIP_VERSION_CHECK='1',DEBIAN_FRONTEND='noninteractive')
    env['PATH']=f'{D}/cargo/bin:{D}/pixi/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin:'+env['PATH']
    return env
def gpu():
    if not shutil.which('nvidia-smi'):fail('Нет nvidia-smi. Нужен инстанс с доступом к RTX 5090.')
    rows=command(['nvidia-smi','--query-gpu=uuid,name,driver_version,memory.free','--format=csv,noheader,nounits'])
    cards=[[c.strip() for c in s.split(',')] for s in rows.splitlines() if 'RTX 5090' in s]
    if not cards:fail('RTX 5090 не обнаружена')
    card=max(cards,key=lambda c:int(c[3]))
    if int(card[2].split('.')[0])<580:fail('Нужен драйвер с поддержкой CUDA 13.x. Драйвер хоста оставлен без изменений.')
    return card
def endpoint(args):
    old=json.loads(STATE.read_text()) if STATE.exists() else {}
    ip=args.ip or os.getenv('PUBLIC_IPADDR') or old.get('ip')
    port=args.port or os.getenv('VAST_TCP_PORT_10100') or old.get('port')
    if ip:ip=str(ipaddress.IPv4Address(ip))
    if port and not 1<=int(port)<=65535:fail('Проверьте внешний TCP-порт')
    return dict(ip=ip,port=int(port) if port else None)
def show_address():
    info=json.loads(STATE.read_text()) if STATE.exists() else {}
    if info.get('ip') and info.get('port'):
        say(f"URL       http://{info['ip']}:{info['port']}/v1",'87')
    else:
        say('Vast → IP & Port Info → найдите внешний порт для 10100/tcp.','221')
        say('Запишите адрес командой  siphonctl address --ip IP --port ПОРТ','221')
    say('Модель    '+ID,'147')
def phase(text):
    if os.getenv('GLIMMER_EVENTS')=='1':print('::glimmer::'+text,flush=True)
def packages(env):
    if env.get('GLIMMER_EVENTS')=='1' and (not Path('/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf').exists() or
        sp.call(['/usr/bin/python3','-I','-c','from PIL import Image,ImageDraw,ImageFont'],stderr=sp.DEVNULL)):
        phase('Установка шрифтов для Telegram')
        try:
            run('apt-get','-o','Acquire::Retries=2','update',env=env,umask=0o022)
            run('apt-get','install','-y','--no-install-recommends','python3-pil','fonts-dejavu-core',env=env,umask=0o022)
        except RuntimeError:phase('Telegram · текстовый режим')
    phase('Системные пакеты Ubuntu')
    needed={'git':'git','curl':'curl','gcc':'build-essential','g++':'build-essential','make':'build-essential',
            'pkg-config':'pkg-config','cmake':'cmake','unzip':'unzip','tar':'tar','xz':'xz-utils'}
    missing={v for k,v in needed.items() if not shutil.which(k,path=env['PATH'])}
    if not Path('/usr/include/openssl/ssl.h').exists():missing.add('libssl-dev')
    if not Path('/etc/ssl/certs/ca-certificates.crt').exists():missing.add('ca-certificates')
    if sp.call(['/usr/bin/python3','-I','-c','import venv,ensurepip'],stderr=sp.DEVNULL):missing.add('python3-venv')
    if missing:
        run('apt-get','-o','Acquire::Retries=3','update',env=env,umask=0o022)
        run('apt-get','-o','Acquire::Retries=3','install','-y','--no-install-recommends',*sorted(missing),env=env,umask=0o022)
    if not PYTHON.is_file() or sp.call([PYTHON,'-I','-m','pip','--version'],stdout=sp.DEVNULL,stderr=sp.DEVNULL):
        run('/usr/bin/python3','-I','-m','venv',CTL/'venv',env=env)
    phase('Установка зависимостей Python')
    check='import aiohttp, huggingface_hub, hf_xet; from aiohttp import web; assert tuple(map(int,aiohttp.__version__.split(".")[:2])) >= (3,12)'
    if sp.call([PYTHON,'-I','-c',check],stderr=sp.DEVNULL):
        run(PYTHON,'-I','-m','pip','install','--retries','5','--timeout','90','aiohttp>=3.12,<4','huggingface_hub>=0.34,<2','hf-xet>=1.1',env=env)
    run(PYTHON,'-I','-c',check,env=env)
    if sp.call([PYTHON,'-I','-c','import tokenizers'],stderr=sp.DEVNULL):
        try:run(PYTHON,'-I','-m','pip','install','tokenizers>=0.20,<1',env=env)
        except RuntimeError:say('Оценка в процессе генерации недоступна. Точные итоги останутся.','221')
PRE=CTL/'siphon-0.3.1-linux'
SOURCE_BIN=BIN
if PRE.is_file() and not SOURCE_BIN.is_file():BIN=PRE
ASSET='siphon-v0.3.1-x86_64-unknown-linux-gnu'
def digest_file(path):
    h=hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda:stream.read(1048576),b''):h.update(chunk)
    return h.hexdigest()
def prebuilt(env):
    with tempfile.TemporaryDirectory(dir=CTL) as stage:
        tmp=Path(stage)
        exe=tmp/'siphon'
        curl=['curl','-fsSL','--proto','=https','--proto-redir','=https','--connect-timeout','8']
        custom=env.get('GLIMMER_BINARY','')
        if custom:
            expected=env.get('GLIMMER_BINARY_SHA256','')
            if not re.fullmatch('[a-f0-9]{64}',expected):fail('Требуется GLIMMER_BINARY_SHA256')
            if custom.startswith('https://'):
                run(*curl,'--max-time','100','--max-filesize','536870912','-o',exe,custom,env=env)
            elif Path(custom).is_absolute() and Path(custom).is_file():
                shutil.copyfile(custom,exe)
            else:fail('Нужен HTTPS URL или абсолютный путь')
            if digest_file(exe)!=expected:fail('SHA-256 бинарника не совпал')
        else:
            url='https://api.github.com/repos/hxyulin/siphon-engine/releases/tags/v0.3.1'
            meta=json.loads(command(curl+['--max-time','15',url],env=env,stderr=sp.DEVNULL))
            if meta.get('tag_name')!='v0.3.1' or meta.get('draft') or meta.get('prerelease'):fail('Нет стабильного v0.3.1')
            archive=tmp/'linux.tar.gz'
            asset=next((a for a in meta['assets'] if a['name']==ASSET+'.tar.gz'),None)
            if not asset or not re.fullmatch(r'sha256:[0-9a-f]{64}',asset.get('digest') or ''):fail('Нет архива с SHA-256')
            url='https://github.com/hxyulin/siphon-engine/releases/download/v0.3.1/'+ASSET+'.tar.gz'
            run(*curl,'--max-time','100','--max-filesize','268435456','-o',archive,url,env=env)
            if 'sha256:'+digest_file(archive)!=asset['digest']:fail('SHA-256 архива не совпал')
            with tarfile.open(archive,'r:gz') as tar:
                entry=tar.getmember(ASSET+'/siphon')
                if not entry.isfile() or not 0<entry.size<=536870912:fail('Ошибка формата бинарника')
                with tar.extractfile(entry) as f, exe.open('xb') as out:shutil.copyfileobj(f,out)
        exe.chmod(0o700)
        os.replace(exe,PRE)
def notice(msg):
    phase(msg)
    with LOG.open('a') as out:print(msg,file=out)
    if os.getenv('GLIMMER_EVENTS')!='1':say(msg)
def prepare_engine(env):
    global BIN
    if PRE.is_file() and listener(LOCAL) and BIN==PRE:return
    if SOURCE_BIN.is_file() or env.get('GLIMMER_FORCE_SOURCE')=='1':
        BIN=SOURCE_BIN
        return build(env)
    if PRE.is_file():
        BIN=PRE
        notice('Siphon · использую готовый файл из кэша')
        return
    notice('Siphon · проверяю готовый бинарник 0.3.1')
    try:
        prebuilt(env)
    except (OSError,ValueError,KeyError,TypeError,AttributeError,EOFError,RuntimeError,sp.SubprocessError,tarfile.TarError) as e:
        notice('Бинарник недоступен или отклонён ('+type(e).__name__+') · сборка из исходников')
        BIN=SOURCE_BIN
        return build(env)
    BIN=PRE
    notice('Siphon · SHA-256 проверен, сборка пропущена')
def switch_source(env):
    global BIN
    if listener(LOCAL):fail('Локальный порт занят, автоматическая замена отменена')
    notice('Готовый Siphon не прошёл проверку · сборка из исходников')
    BIN=SOURCE_BIN
    build(env)
    PRE.unlink(missing_ok=True)
def prepare_runtime(card,env):
    try:cuda_env(card,True)
    except (RuntimeError,OSError,sp.SubprocessError):
        if BIN!=PRE:raise
        switch_source(env)
        cuda_env(card,True)
def install_start(card,env):
    if BIN!=PRE or listener(LOCAL):return start_model(card)
    try:
        fresh=start_model(card)
    except (RuntimeError,OSError,ValueError,sp.SubprocessError):
        if listener(LOCAL) or (int(card[3])<18500 and int(gpu()[3])<18500):raise
    else:
        if not fresh:return False
        try:api(LOCAL,n=16,timeout=180)
        except (RuntimeError,OSError,ValueError):
            terminate(LOCAL,'siphon')
        else:
            notice('Готовый Siphon · тест генерации пройден')
            return True
    switch_source(env)
    card=gpu()
    cuda_env(card,True)
    return start_model(card)
def build(env):
    src=D/'engine'
    if not (src/'.git').is_dir():
        if shutil.disk_usage(D).free<36*2**30:fail('Для установки с нуля освободите минимум 36 GiB на /workspace')
        if src.exists() and any(src.iterdir()):fail('Каталог engine не пуст. Его содержимое сохранено.')
        with tempfile.TemporaryDirectory(dir=CTL) as tmp:
            phase('Загрузка исходников Siphon')
            run('git','clone','--filter=blob:none','--no-checkout','https://github.com/hxyulin/siphon-engine.git',tmp,env=env)
            run('git','-C',tmp,'checkout','--detach',ENGINE_REV,env=env)
            os.replace(tmp,src)
    rev=command(['git','-C',src,'rev-parse','HEAD'])
    if not rev.startswith(ENGINE_REV):fail('Другая ревизия в engine. Существующий репозиторий сохранён. Ожидается '+ENGINE_REV)
    if not BIN.is_file():
        phase('Загрузка модулей Siphon')
        run('git','-C',src,'submodule','update','--init','--recursive',env=env)
        for exe,url,opts in [('cargo/bin/rustup','https://sh.rustup.rs',['-y','--no-modify-path','--profile','minimal','--default-toolchain','stable']),
                             ('pixi/bin/pixi','https://pixi.sh/install.sh',[])]:
            if not (D/exe).is_file():
                phase('Загрузка '+Path(exe).name)
                init=CTL/(Path(exe).name+'-init.sh')
                run('curl','-fsSL','--proto','=https','--proto-redir','=https','--retry','5',url,'-o',init,env=env)
                run('bash',init,*opts,env=env)
        phase('Сборка Siphon · Rust / CUDA')
        run(D/'pixi/bin/pixi','run','cargo','build','--release','-p','siphon-cli',cwd=src,env=env)
    write(CTL/'revision',rev+'\n')
def cuda_env(card,install=False):
    env=system_env()
    pixi=D/'engine/.pixi/envs/default'
    def library():
        return next((f for root in [D/'venv',CTL/'venv',pixi,Path('/usr/local/cuda/lib64')]
                     for f in root.rglob('libnvrtc.so.13*') if f.is_file()),None)
    lib=library()
    if not lib and install:
        phase('Загрузка библиотеки NVRTC')
        run(PYTHON,'-I','-m','pip','install','nvidia-cuda-nvrtc>=13.5,<13.6',env=env)
        lib=library()
    if not lib:fail('Не найдена libnvrtc.so.13. Повторите install.')
    env['LD_LIBRARY_PATH']=':'.join(filter(None,[str(lib.parent),str(pixi/'lib'),env.get('LD_LIBRARY_PATH')]))
    env['CUDA_VISIBLE_DEVICES']=card[0]
    env['PATH']=str(pixi/'bin')+':'+env['PATH']
    return env
def weights():
    from huggingface_hub import HfApi,snapshot_download
    for owner,name in [('melkorvp',MODEL),('meta-models',DRAFT)]:
        dest=D/name
        repo=owner+'/'+name
        marker=dest/'.verified-revision'
        manifest=CTL/(name+'.json')
        pinned=marker.read_text().strip() if marker.exists() else None
        meta=json.loads(manifest.read_text()) if manifest.exists() else None
        def progress(m,mode,count=0):
            write(CTL/'transfer',json.dumps(dict(label='30B' if name==MODEL else 'DFlash',folder=name,
                                                  mode=mode,verified=count,bytes=sum(v[0] for v in m['files'].values()))))
        def valid(m):
            done=0
            progress(m,'SHA-256')
            if not (dest/'config.json').is_file():return False
            for filename,(size,sha) in m['files'].items():
                f=dest/filename
                if not f.is_file() or f.stat().st_size!=size:return False
                h=hashlib.sha256()
                with f.open('rb') as inp:
                    for block in iter(lambda:inp.read(8<<20),b''):
                        h.update(block)
                        done+=len(block)
                        if done//(128<<20)!=(done-len(block))//(128<<20):progress(m,'SHA-256',done)
                if h.hexdigest()!=sha:return False
                print('SHA-256 OK',filename,flush=True)
            return True
        if not (meta and meta['revision']==pinned and valid(meta)):
            for attempt in range(5):
                try:
                    info=HfApi().model_info(repo,revision=pinned,files_metadata=True)
                    pinned=info.sha
                    files=[s for s in info.siblings if s.rfilename.startswith('model') and s.rfilename.endswith('.safetensors')]
                    if not files or (owner=='melkorvp' and len(files)!=5):raise SystemExit('Неожиданный состав весов '+repo)
                    if any(not f.lfs or not f.lfs.sha256 for f in files):raise SystemExit('Не найдены SHA-256 для '+repo)
                    meta=dict(revision=pinned,files={s.rfilename:[s.size,s.lfs.sha256] for s in files})
                    if marker.exists() and valid(meta):break
                    missing=sum(s.size for s in files if not (dest/s.rfilename).is_file())
                    if shutil.disk_usage(D).free<missing+(2<<30):raise SystemExit('Недостаточно места для '+repo)
                    progress(meta,'веса')
                    snapshot_download(repo,revision=pinned,local_dir=dest,max_workers=4,
                        allow_patterns=['model*.safetensors','*.json','*.txt','*.model','*.tiktoken','*.jinja','*.bpe','*.vocab','*.md'])
                    if not valid(meta):raise SystemExit('Ошибка SHA-256 или отсутствует config.json у '+repo)
                    break
                except Exception as e:
                    print(repo,'attempt',attempt+1,type(e).__name__,flush=True)
                    if attempt==4:raise
                    if attempt==1:
                        from huggingface_hub import constants
                        constants.HF_HUB_DISABLE_XET=True
                        os.environ['HF_HUB_DISABLE_XET']='1'
                    time.sleep(3*(attempt+1))
        if owner=='melkorvp':
            idx=json.loads((dest/'model.safetensors.index.json').read_text())
            if set(idx['weight_map'].values())!=set(meta['files']):fail('Индекс весов не совпадает с файлами')
        write(manifest,json.dumps(meta))
        write(marker,pinned)

def getkey(who='owner'):
    k=(CTL/(who+'.key')).read_text().strip()
    if not re.fullmatch('[0-9a-f]{64}',k):fail('Некорректный ключ '+who)
    return k
def newkey(who):
    write(CTL/(who+'.key'),secrets.token_hex(32)+'\n')
from collections import deque
PROFILE=CTL/'profile.json'
LIVE=CTL/'live.json'
DRAIN=CTL/'drain'
VERSION='2.0'
PROFILES=[
 ('Solo',1,524288),('Duo',2,524288),('Swarm',4,210000),('Team',8,131072),
 ('Long',1,1048576),('Light',2,65536)]
CONTEXTS=[8192,16384,32768,65536,131072,210000,262144,524288,786432,1048576]
OUTPUTS=[0,1024,2048,4096,8192,16384,32768,65536,131072]
def setting(streams=1,context=524288,output=0):
    n,c,o=streams,context,output
    n,c,o=int(n),int(c),int(o)
    if not 1<=n<=128:fail('Потоки от 1 до 128')
    if not 2048<=c<=1048576:fail('Контекст от 2048 до 1 048 576')
    if not 0<=o<c:fail('Лимит ответа должен быть меньше контекста. 0 снимает лимит шлюза.')
    return dict(streams=n,context=c,output=o)
def readjson(path,default=None):
    try:return json.loads(path.read_text())
    except (OSError,ValueError):return default
def config():
    return setting(**json.loads(PROFILE.read_text())) if PROFILE.exists() else setting()
def describe(cfg):
    name=next((x for x,n,c in PROFILES if (n,c)==(cfg['streams'],cfg['context'])),'Custom')
    return f"{name}  ·  B{cfg['streams']}  ·  ctx {fmt(cfg['context'])}  ·  ответ {fmt(cfg['output']) if cfg['output'] else 'авто'}"
def fmt(v):
    return f'{v:,}'.replace(',',' ')
def live():
    s=readjson(LIVE,{})
    return s if time.time()-s.get('at',0)<4 else {}
def active():
    s=live()
    return len(s.get('rows',[]))+s.get('waiting',0)
@contextlib.contextmanager
def quiet_gateway():
    write(DRAIN,str(os.getpid()))
    try:
        time.sleep(.45)
        if active():fail('Есть активные запросы. Дождитесь их завершения.')
        yield
    finally:DRAIN.unlink(missing_ok=True)
def apply_profile(nextcfg):
    previous=config()
    check_ports()
    kind,_=role(PUBLIC)
    if kind=='previous':fail('Сначала установите новый шлюз.')
    running=role(LOCAL)[0]=='siphon' or kind=='gateway'
    if running and previous==nextcfg:
        say('Профиль уже выбран')
        return
    if running:
        with step('Завершение прежнего профиля'):
            with quiet_gateway():stop()
    try:
        write(PROFILE,json.dumps(nextcfg))
        with step('Применяю '+describe(nextcfg)):
            start_model(gpu())
            public_service()
            verify(PUBLIC)
    except BaseException as error:
        write(PROFILE,json.dumps(previous))
        if running:
            try:
                with step('Запускаю предыдущий профиль'):
                    stop()
                    start_model(gpu())
                    public_service()
                    verify(PUBLIC)
            except BaseException as rollback:
                fail(f'Сбой отката. Проверьте siphonctl raw. {rollback}')
            fail(f'Предыдущий профиль восстановлен. {error}')
        with contextlib.suppress(OSError,RuntimeError):stop()
        fail(f'Профиль не запущен. {error}')
    say('Готово  '+describe(nextcfg),'121')
    say('При уменьшении контекста обновите limit.context в OpenCode.','221')

class Estimate:
    # Count text locally in bounded windows. Chunk boundaries are not tokens.
    def __init__(self,tokenizer):
        self.tokenizer=tokenizer
        self.pending=b''
        self.text=''
        self.done=0
        self.chars=0
        self.usage={}
    def feed(self,chunk):
        if not self.tokenizer:return
        self.pending+=chunk
        if len(self.pending)>1048576:self.pending=b''
        while b'\n' in self.pending:
            line,self.pending=self.pending.split(b'\n',1)
            if not line.startswith(b'data:'):continue
            try:
                item=json.loads(line[5:])
                if isinstance(item.get('usage'),dict):self.usage=item['usage']
                delta=item['choices'][0]['delta']
                parts=[delta.get(k) for k in ('content','reasoning_content','reasoning')]
                for call in delta.get('tool_calls') or []:
                    parts.append((call.get('function') or {}).get('arguments'))
                new=''.join(x for x in parts if isinstance(x,str))
                self.text+=new
                self.chars+=len(new)
                if len(self.text)>4096:
                    self.done+=self.tokens(self.text[:-128])
                    self.text=self.text[-128:]
            except (TypeError,KeyError,IndexError,ValueError,AttributeError):pass
    def tokens(self,text):
        if not self.tokenizer:return 0
        try:return len(self.tokenizer.encode(text,add_special_tokens=False).ids)
        except Exception:return 0
    def count(self):
        count=self.usage.get('completion_tokens')
        return count if type(count)==int and count>0 else self.done+self.tokens(self.text)
def gateway(port,host):
    from aiohttp import web,ClientSession,ClientTimeout,ClientError
    cfg=config()
    public=port==PUBLIC
    queue=asyncio.Semaphore(cfg['streams'])
    rows={}
    waiting=0
    tokenizer=None
    if public:
        try:
            from tokenizers import Tokenizer
            tokenizer=Tokenizer.from_file(str(D/MODEL/'tokenizer.json'))
            tokenizer.no_truncation()
            tokenizer.no_padding()
        except Exception:print('Live tokenizer unavailable. Final engine metrics remain active.',flush=True)
    def publish():
        if not public:return
        status={'pid':os.getpid(),'version':VERSION,'at':time.time(),'waiting':waiting,
            'rows':list(rows.values()),'tokenizer':tokenizer is not None,'profile':cfg}
        tmp=CTL/'live.tmp'
        try:
            tmp.write_text(json.dumps(status))
            tmp.replace(LIVE)
        except OSError:pass
    async def pulse():
        while True:
            publish()
            await asyncio.sleep(.3 if rows else 1)
    async def context(app):
        task=asyncio.create_task(pulse())
        yield
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):await task
        if public and readjson(LIVE,{}).get('pid')==os.getpid():LIVE.unlink(missing_ok=True)
    async def proxy(req):
        nonlocal waiting
        auth=req.headers.get('Authorization','').encode()
        who=next((w for w in ['owner','friend'] if hmac.compare_digest(auth,('Bearer '+getkey(w)).encode())),None)
        if not who:raise web.HTTPUnauthorized()
        post=req.method=='POST'
        data=None
        rid=secrets.token_hex(6)
        acquired=False
        estimator=None
        if post:
            if req.content_type!='application/json':raise web.HTTPUnsupportedMediaType()
            if public and DRAIN.exists():
                try:
                    if Path('/proc',str(int(DRAIN.read_text()))).exists():raise web.HTTPServiceUnavailable(headers={'Retry-After':'5'})
                except (OSError,ValueError):pass
            if waiting>=max(8,2*cfg['streams']):raise web.HTTPTooManyRequests(headers={'Retry-After':'5'})
            waiting+=1
            publish()
            try:
                try:data=await asyncio.wait_for(req.read(),90)
                except asyncio.TimeoutError:raise web.HTTPRequestTimeout()
                try:body=json.loads(data)
                except (ValueError,RecursionError):raise web.HTTPBadRequest()
                if not isinstance(body,dict):raise web.HTTPBadRequest()
                if cfg['output']:
                    for key in ('max_tokens','max_completion_tokens'):
                        if key in body and (type(body[key])!=int or body[key]<1):raise web.HTTPBadRequest()
                        if key in body:body[key]=min(body[key],cfg['output'])
                    if not {'max_tokens','max_completion_tokens'} & body.keys():body['max_tokens']=cfg['output']
                    data=json.dumps(body,ensure_ascii=False).encode()
                try:await asyncio.wait_for(queue.acquire(),timeout=90)
                except asyncio.TimeoutError:raise web.HTTPTooManyRequests(headers={'Retry-After':'5'})
                acquired=True
            finally:
                waiting-=1
                if not acquired:publish()
        try:
            if post:
                row=rows[rid]=dict(user=who,start=time.time(),inp=0,out=0,chars=0,first=0)
                est=Estimate(tokenizer)
                publish()
                if tokenizer and isinstance(body.get('messages'),list):
                    def estimate_in():
                        text='\n'.join(str(m.get('content','')) for m in body['messages'] if isinstance(m,dict))
                        if body.get('tools'):text+=json.dumps(body['tools'],ensure_ascii=False)
                        return sum(est.tokens(text[i:i+32768]) for i in range(0,len(text),32768))
                    async def estimate():
                        with contextlib.suppress(Exception):row['inp']=await asyncio.to_thread(estimate_in)
                    estimator=asyncio.create_task(estimate())
                last=0
            async with ClientSession(timeout=ClientTimeout(total=None,sock_connect=8,sock_read=3600)) as client:
                async with client.request(req.method,f'http://127.0.0.1:{LOCAL}'+req.path,data=data,
                        headers={'Content-Type':'application/json','Accept-Encoding':'identity'},allow_redirects=False) as upstream:
                    mime=upstream.headers.get('Content-Type','application/json')
                    response=web.StreamResponse(status=upstream.status,headers={
                        'Content-Type':mime,'Cache-Control':'no-store','X-Accel-Buffering':'no'})
                    await response.prepare(req)
                    async for chunk in upstream.content.iter_any():
                        await response.write(chunk)
                        if post and 'event-stream' in mime:
                            est.feed(chunk)
                            if not row['first']:row['first']=time.time()
                            if time.monotonic()-last>=.24:
                                last=time.monotonic()
                                row.update(out=est.count(),chars=est.chars)
                    await response.write_eof()
                    return response
        except (ClientError,asyncio.TimeoutError):raise web.HTTPBadGateway()
        finally:
            if estimator:estimator.cancel()
            if acquired:
                rows.pop(rid,None)
                queue.release()
                publish()
    app=web.Application(client_max_size=16*1024*1024)
    app.cleanup_ctx.append(context)
    app.router.add_get('/v1/models',proxy,allow_head=False)
    app.router.add_post('/v1/chat/completions',proxy)
    web.run_app(app,host=host,port=port,access_log=None,handler_cancellation=True,shutdown_timeout=5)

def unit(n):
    return f'{n:.1f}' if n else '—'
def tracefile():
    try:
        kind,pid=role(LOCAL)
        if kind=='siphon':
            path=(Path('/proc')/str(pid)/'fd/1').resolve()
            if path in [ENGINE_LOG,D/'siphon.log']:return path
    except (OSError,RuntimeError):pass
    return max([ENGINE_LOG,D/'siphon.log'],key=lambda f:f.stat().st_mtime if f.exists() else 0)
class Meter:
    def __init__(self):
        self.log=deque(maxlen=500)
        self.pos=0
        self.file=None
        self.partial=b''
        self.nextcheck=0
        self.reset()
    def reset(self):
        self.n=self.inp=self.out=self.cache=self.err=self.timed=self.sec=0
        self.points=deque(maxlen=120)
    @property
    def avg(self):return self.timed/self.sec if self.sec else 0
    def add(self,text,c='mint',stamp=None):
        self.log.append((stamp or time.strftime('%H:%M:%S',time.gmtime()),text,c))
    def parse(self,line):
        stamp=line[11:19] if re.match(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d',line) else None
        if 'siphon serve ' in line and 'starting with' in line:
            self.reset()
            self.add('✧  Запуск Siphon · прогрев CUDA','iris',stamp)
        elif 'DFlash-2 drafter' in line and 'loaded' in line:self.add('✧  DFlash-2 загружен','pink',stamp)
        elif 'engine ready' in line:self.add('♥  Glimmer готов к работе','mint',stamp)
        elif 'request id=' in line and '/v1/chat/completions' in line:
            m=dict(re.findall(r'\b(status|prompt|output|tok_s|cached|ms|queue_ms|per_round)=([0-9]+(?:\.[0-9]+)?)',line))
            if m.get('status')!='200':
                self.err+=1
                self.add('×  Запрос завершён с HTTP '+m.get('status','?'),'red',stamp)
                return
            if not {'output','prompt'}<=m.keys():return
            p,o=int(m['prompt']),int(m['output'])
            d=re.search(r'decode=\d+ \(([\d.]+)s\)',line)
            sec=float(d[1]) if d else 0
            speed=float(m.get('tok_s',0)) or (o/sec if sec>0 else 0)
            self.n+=1;self.inp+=p;self.out+=o;self.cache+=int(m.get('cached',0))
            if speed>0 and o:
                self.points.append(speed)
                self.sec+=sec or o/speed
                self.timed+=o
            ms=float(m.get('ms',0))
            self.add(f'✓  ↑ {fmt(p)}   ↓ {fmt(o)}   ·   {unit(speed)} ток/с   ·   {ms/1000:.2f} с','sky' if 'stream=true' in line else 'mint',stamp)
        elif any(x in line.lower() for x in ('out of memory','cuda_error_out_of_memory','allocation failed')):
            self.add('×  Мало VRAM. Уменьшите Batch или контекст.','red',stamp)
        elif 'panicked at' in line or 'segmentation fault' in line.lower():
            self.add('×  Ошибка движка. Подробности в siphonctl raw.','red',stamp)
    def tick(self):
        if time.monotonic()>=self.nextcheck:
            self.nextcheck=time.monotonic()+2
            path=tracefile()
            if path!=self.file:
                self.file=path;self.pos=0;self.partial=b'';self.reset()
        try:
            stat=self.file.stat()
            if getattr(self,'inode',None)!=stat.st_ino or self.pos>stat.st_size:
                self.pos=0;self.partial=b'';self.reset();self.inode=stat.st_ino
            if self.pos==stat.st_size:return
            with self.file.open('rb') as f:
                f.seek(self.pos)
                chunk=f.read(2**20)
                self.pos=f.tell()
            lines=(self.partial+chunk).split(b'\n')
            self.partial=lines.pop()[-16384:]
            for row in lines:
                with contextlib.suppress(ValueError,OverflowError):self.parse(row.decode(errors='replace'))
        except OSError:pass
def pretty_logs():
    m=Meter()
    m.tick()
    if TTY:header()
    say('♡  Журнал Glimmer   ·   ↑ вход  ↓ выход   ·   Ctrl+C выход','213')
    last=None
    frame=0
    while True:
        m.tick()
        if TTY:print('\r\033[K',end='')
        for stamp,text,c in list(m.log)[-22:]:
            say(color(stamp,'110')+'  '+color(text,PALETTE[c]),'147')
        m.log.clear()
        status=(bool(live()),active())
        if status!=last:
            say('♥  Шлюз онлайн  ·  в работе и очереди '+str(status[1]) if status[0] else '◇  Шлюз не сообщает статус','121' if status[0] else '221')
            last=status
        if TTY:
            face='(=^.^=)' if frame%12 else '(=-.-=)'
            mood='Генерация' if status[1] else ('Жду запросы' if status[0] else 'Ожидаю запуск')
            print('  '+color(face,'218')+'  '+color('✦✧⋆✧'[frame%4],'147')+'  '+mood+color('  ·  Ø '+unit(m.avg)+' ток/с   ·   ↓ '+fmt(m.out),'117'),end='',flush=True)
            frame+=1
        time.sleep(.45)
def gpustat():
    try:
        rows=command(['nvidia-smi','--query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw','--format=csv,noheader,nounits'],stderr=sp.DEVNULL,timeout=2)
        row=next(l for l in rows.splitlines() if 'RTX 5090' in l)
        return [int(float(v)) if re.fullmatch(r'[\d.]+',v.strip()) else 0 for v in row.split(',')[1:]]
    except Exception:return None

import math,select,termios,tty
PALETTE=dict(pink=218,sky=117,iris=147,mint=121,red=210,gold=222,dim=110,ink=234,white=255,edge=61)
def bar(v,n):
    i=min(n,max(0,round(n*v)))
    return '━'*i+'┄'*(n-i)
def chart(points,n):
    a=list(points)[-n:]
    peak=max(a+[1])
    return ('·'*(n-len(a)))+''.join('▁▂▃▄▅▆▇█'[min(7,int(7*x/peak))] for x in a)
class Screen:
    def __init__(self,w,h):
        self.w=min(w-1,110)
        self.h=h
        self.rows=[[] for _ in range(h)]
    def put(self,y,x,text,c='white',b=False,sel=False):
        if y<0 or y>=self.h or x>=self.w:return
        text=''.join(ch for ch in str(text) if ch>=' ' and ch!='\x7f')[:self.w-x]
        self.rows[y].append((x,text,c,b,sel))
    def frame(self):
        out=[]
        for row in self.rows:
            x=0;s=''
            for col,t,c,b,sel in sorted(row):
                if x>col:continue
                s+=' '*(col-x)
                if not os.getenv('NO_COLOR'):
                    s+=f'\033[{"1;" if b else ""}38;5;{PALETTE["ink"] if sel else PALETTE[c]}m'
                    if sel:s+=f'\033[48;5;{PALETTE[c]}m'
                elif sel:s+='\033[7m'
                s+=t+'\033[0m'
                x=col+len(t)
            out.append(s+'\033[K')
        return out
class Panel:
    tabs=['Обзор','Режимы','Журнал','Управление']
    actions=[('start','Запустить'),('stop','Остановить'),('restart','Перезапустить'),('bench','Замер скорости'),('status','Проверить API')]
    def __init__(self,demo=False):
        self.demo=demo;self.tab=0;self.cursor=0;self.offset=0
        self.cfg=setting() if demo else config()
        self.edit=self.cfg.copy()
        self.m=Meter();self.state={};self.gpu=None
        self.tickno=0;self.started=time.monotonic();self.notice='';self.until=0
        self.backend=None
        self.proc=None;self.confirm=None;self.paused=None;self.editing=None;self.line=''
        self.result='';self.exiting=False;self.demo_on=True;self.keybuf=b''
        self.inner=readjson(STATE,{}) if not demo else {}
        if demo:
            self.cfg=setting(2,524288);self.edit=self.cfg.copy()
            self.m.add('♥  Glimmer готов к работе','mint','12:01:00')
            for i,v in enumerate([145,162,183,158,208,194,152,167,182,211,191,176]):self.sample(i,v)
    def sample(self,i,v):
        self.m.parse(f'2026-12-19T12:01:{i%60:02}.123Z request id=demo route="POST /v1/chat/completions" status=200 ms={2100+i*7} prompt={1180+i*127} cached={200+i} output={323+i*7} tok_s={v} stream=true')
    def poll(self):
        self.tickno+=1
        if self.demo:
            t=self.tickno
            if self.demo_on and t%44==0:self.sample(12+t//44,177+(t%31))
            self.gpu=[18464+int(math.sin(t/14)*80),32607,int(77+15*math.cos(t/10)),58,332] if self.demo_on else [4,32607,0,27,18]
            self.state={'rows':[dict(user='owner',start=time.time()-t%44*.13,first=time.time()-.1-t%44*.13,inp=4271,out=round(24*(t%44)))],'waiting':0,'tokenizer':True} if self.demo_on else {}
            return
        if self.tickno%3==1:
            self.m.tick()
            self.state=live()
            if self.backend is False:self.state={}
            self.cfg=config()
        if self.proc and self.proc.poll() is not None:
            self.command_log.seek(0)
            result=self.command_log.read().decode(errors='replace')
            self.command_log.close()
            self.proc=None
            if self.result=='bench':
                lines=[l for l in result.splitlines() if 'ток/с' in l]
                if lines:self.m.add('✧  '+lines[-1].strip(),'gold')
            errs=[l for l in result.splitlines() if '×' in l]
            rc=self._proc.returncode
            self.tell((errs[-1].strip() if errs else 'Ошибка. См. siphonctl raw') if rc else 'Готово  ♡  '+self.result,'red' if rc else 'mint')
            self.cfg=config();self.edit=self.cfg.copy()
    def tell(self,s,c='pink'):
        self.notice=s;self.until=time.monotonic()+6;self.m.add(s,c)
    def apply(self,cmd):
        if self.proc:return
        if self.demo:
            if cmd[0]=='profile':self.cfg=self.edit.copy();self.demo_on=True
            if cmd[0] in ('start','stop','restart'):self.demo_on=cmd[0]!='stop'
            self.tell('Демо  ·  настройки сервера не менялись')
            return
        if cmd[0] in ['profile','restart','stop'] and active():
            self.tell('Запросы ещё идут. Дождитесь завершения.','gold');return
        self.result=cmd[0]
        self.command_log=tempfile.TemporaryFile(dir=CTL)
        self.proc=self._proc=sp.Popen([str(LAUNCH),*cmd],stdout=self.command_log,stderr=sp.STDOUT,stdin=sp.DEVNULL,start_new_session=True)
        self.m.add('◇  '+cmd[0]+'  ·  выполняется','gold')
    def request(self,cmd):
        if self.proc:self.tell('Выполняется предыдущая команда');return
        if cmd[0] in ['stop','restart','profile']:self.confirm=cmd
        else:self.apply(cmd)
    def switch(self,t):
        self.tab=t%4;self.cursor=self.offset=0;self.paused=None;self.edit=self.cfg.copy()
    def adjust(self,d):
        e=self.edit
        if self.cursor==0:
            idx=next((i for i,(_,n,c) in enumerate(PROFILES) if (n,c)==(e['streams'],e['context'])),0)
            _,n,c=PROFILES[(idx+d)%len(PROFILES)]
            e.update(streams=n,context=c)
        elif self.cursor==1:e['streams']=min(128,max(1,e['streams']+d))
        elif self.cursor in [2,3]:
            name='context' if self.cursor==2 else 'output'
            options=CONTEXTS if name=='context' else [v for v in OUTPUTS if v<e['context']]
            seq=sorted(set(options+[e[name]]))
            e[name]=seq[(seq.index(e[name])+d)%len(seq)]
        if e['output']>=e['context']:e['output']=0
    def handle(self,k):
        if k in ('ctrlc','q'):self.exiting=True;return
        if self.editing:
            if k=='esc':self.editing=None
            elif k=='bs':self.line=self.line[:-1]
            elif k=='enter':
                try:
                    test=self.edit.copy();test[self.editing]=int(self.line)
                    self.edit=setting(**test)
                    self.editing=None
                except (ValueError,RuntimeError):self.tell('Проверьте значение','red')
            elif k.isdigit() and len(self.line)<7:self.line+=k
            return
        if self.confirm:
            cmd=self.confirm;self.confirm=None
            if k=='enter':self.apply(cmd)
            return
        if k=='esc':
            if self.tab:self.switch(0)
            else:self.exiting=True
        elif k=='tab':self.switch(self.tab+1)
        elif k in ('1','2','3','4'):self.switch(int(k)-1)
        elif k in ('l','p','b'):
            if k=='b':self.request(['bench'])
            else:self.switch(1 if k=='p' else 2)
        elif self.tab==2 and k==' ':
            self.paused=list(self.m.log) if self.paused is None else None;self.offset=0
        elif k in ('up','down','left','right'):
            d=-1 if k in ('up','left') else 1
            if self.tab==1:
                if k in ('up','down'):self.cursor=(self.cursor+d)%5
                else:self.adjust(d)
            elif self.tab==2 and k in ('up','down'):
                if self.paused is None:self.paused=list(self.m.log)
                self.offset=max(0,min(len(self.paused)-1,self.offset-d))
            elif self.tab==3 and k in ('up','down'):self.cursor=(self.cursor+d)%len(self.actions)
            else:self.switch(self.tab+d)
        elif k=='enter':
            if self.tab==0:self.switch(1)
            elif self.tab==3:self.request([self.actions[self.cursor][0]])
            elif self.tab==1:
                if self.cursor==4:
                    e=self.edit
                    self.request(['profile','--streams',str(e['streams']),'--context',str(e['context']),'--output',str(e['output'])])
                elif self.cursor==0:self.adjust(1)
                else:self.editing=['','streams','context','output'][self.cursor];self.line='';self.until=0
    def draw(self,width,height):
        s=Screen(width,height);put=s.put;w=s.w;h=s.h;t=self.tickno
        if w<69 or h<22:
            put(1,1,'(=^.^=)  Glimmer','pink')
            put(3,1,'Расширьте терминал до 70 × 22','sky')
            put(5,1,'Q · выход','dim')
            return s
        m=self.m
        on=bool(self.state)
        face='(=^.^=)' if t%35>2 else '(=-.-=)'
        put(0,2,face+'  G L I M M E R','pink',True)
        put(0,26,'✦  SIPHON   /   NVFP4','iris')
        put(0,w-19,'ДЕМО  ' if self.demo else 'API   ','gold' if self.demo else 'dim')
        put(0,w-13,('● ОНЛАЙН' if on else '○ НЕТ СВЯЗИ'),'mint' if on else 'gold',True)
        for i,name in enumerate(self.tabs):
            put(2,2+sum(len(n)+6 for n in self.tabs[:i]),f' {i+1} {name} ','iris' if i==self.tab else 'dim',i==self.tab,i==self.tab)
        def rule(y):
            pos=t//2%(w-5)
            put(y,1,'─'*pos,'edge')
            put(y,1+pos,'✧','pink')
            put(y,2+pos,'─'*(w-4-pos),'edge')
        rule(3)
        def events(y,end,rows):
            for j,(stamp,txt,c) in enumerate(rows[-max(1,end-y):]):
                if y+j>=end:break
                put(y+j,2,stamp,'dim')
                put(y+j,12,txt,c)
        rows=self.state.get('rows',[])
        if self.tab==0:
            put(4,2,describe(self.cfg),'iris',True)
            put(4,w-15,'DFlash-2','pink')
            col=(w-4)//3
            for i,(label,value,c) in enumerate([('↑  ВХОД',fmt(m.inp),'sky'),('↓  ВЫХОД',fmt(m.out),'pink'),('СР. СКОРОСТЬ',unit(m.avg)+' ток/с','mint')]):
                put(6,2+i*col,label,'dim');put(7,2+i*col,value,c,True)
            put(8,2,'График  '+chart(m.points,w-29),'iris')
            put(8,w-17,'пик '+unit(max(m.points,default=0)),'dim')
            put(9,2,f'Ответов {m.n}   ·   кэш {fmt(m.cache)}   ·   ошибок {m.err}   ·   за запуск','dim')
            n=self.cfg['streams']
            put(11,2,f'♥  Активны {len(rows)}/{n}   ·   в очереди {self.state.get("waiting",0)}','mint')
            if rows:
                inp=sum(r['inp'] for r in rows);out=sum(r['out'] for r in rows)
                speed=sum(r['out']/max(time.time()-r['first'],.2) for r in rows if r['first'])
                value=f'≈ ↑ {fmt(inp)}   ↓ {fmt(out)}   ·   {unit(speed)} ток/с' if (inp or out) else 'Ожидаю счётчики Siphon…'
                put(12,2,'Сейчас   '+value,'pink')
            else:put(12,2,'Можно отправить запрос  '+face if on else 'Шлюз выключен или обновляется','dim')
            if self.gpu:
                u,total,busy,temp,power=self.gpu
                put(14,2,f'VRAM  {bar(u/max(total,1),max(7,w-57))}  {u/1024:.1f}/{total/1024:.1f} GiB   GPU {busy}%   {temp}°C  {power} W','gold' if u>total*.91 else 'sky')
            else:put(14,2,'GPU   ·   ожидаю nvidia-smi','dim')
            y=15
            if h>=27 and rows:
                put(y,2,'─'*4+'  В эфире  '+'─'*(w-19),'edge')
                y+=1
                slots=min(len(rows),h-24,8)
                for i,r in enumerate(rows[:slots]):
                    nick='Вы' if r['user']=='owner' else 'Друг'
                    duration=max(time.time()-r['start'],0)
                    msg=f"≈ ↑ {fmt(r['inp'])}   ↓ {fmt(r['out'])}" if r['inp'] or r['out'] else 'ожидание данных'
                    put(y,2,f" {i+1:02}  {nick:<5}   {duration:5.1f} с   {msg}",'pink' if nick=='Друг' else 'sky')
                    y+=1
            put(y,2,'─'*4+'  Последние события  '+'─'*(w-28),'edge')
            events(y+1,h-4,list(m.log))
        elif self.tab==1:
            put(4,2,'Сейчас   '+describe(self.cfg),'dim')
            e=self.edit
            values=[describe(e).split('  ·')[0],str(e['streams']),fmt(e['context']),fmt(e['output']) if e['output'] else 'авто']
            for i,label in enumerate(['Профиль','Batch  /  --streams','Контекст  /  --context','Лимит ответа API','Применить и проверить']):
                text='  '+label.ljust(26)+(('‹  '+values[i]+'  ›') if i<4 else '↵')
                put(6+i*2,2,('♥' if self.cursor==i else ' ')+text.ljust(w-6),'pink' if self.cursor==i else 'sky',i==self.cursor,i==self.cursor)
            put(15,2,'↑↓ поле   ←→ значение   Enter ввод числа / применить','iris')
            put(16,2,'Контекст задаётся движку. Память общая для активных сессий.','dim')
            put(17,2,'При ошибке запуска попробуем вернуть прежний режим.','gold')
            if h>=24:put(18,2,'Для OpenCode проверьте limit.context после смены режима.','dim')
        elif self.tab==2:
            history=self.paused if self.paused is not None else list(m.log)
            put(4,2,('Ⅱ  Пауза' if self.paused is not None else '●  Сейчас')+'   ·   ↑↓ прокрутка   ·   Пробел пауза / продолжить','gold' if self.paused is not None else 'mint')
            start=max(0,len(history)-self.offset-(h-10))
            events(6,h-4,history[start:])
        else:
            put(4,2,ID+'   ·   '+('API отвечает' if on else 'нет телеметрии'),'iris')
            for i,(cmd,name) in enumerate(self.actions):
                put(6+2*i,2,((' ♥  ' if i==self.cursor else '    ')+name.ljust(28)+'siphonctl '+cmd).ljust(w-6),'pink' if self.cursor==i else 'sky',i==self.cursor,i==self.cursor)
            ip=self.inner.get('ip');port=self.inner.get('port')
            put(16,2,f'http://{ip}:{port}/v1' if ip and port else 'Локальный API · 127.0.0.1:10100/v1','dim')
            put(17,2,'HTTP без TLS  ·  ключи скрыты  ·  выход не отключает API','gold')
        rule(h-4)
        if self.confirm:
            msg={'profile':'Изменить профиль с перезапуском?','stop':'Остановить API и модель?','restart':'Перезапустить API и модель?'}[self.confirm[0]]
            put(h-3,2,msg+'   Enter да  /  Esc нет','gold',True)
        elif self.editing:
            put(h-3,2,'Введите число   '+self.line+'▏    Enter сохранить  ·  Esc отмена','gold',True)
        elif self.proc:put(h-3,2,'⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'[t%10]+'  '+self.result+'  ·  выполняется…','gold')
        elif time.monotonic()<self.until:put(h-3,2,self.notice,'pink')
        else:put(h-3,2,'Tab раздел   P режимы   L журнал   B тест   Q выход','iris')
        if self.editing and time.monotonic()<self.until:put(h-2,2,self.notice,'red')
        else:put(h-2,2,'≈ оценка текста   ·   итоги по журналу Siphon   ·   UTC','dim')
        return s
    def run(self):
        if not sys.stdin.isatty() or not TTY:fail('Нужен интерактивный терминал. Для вывода без панели используйте status.')
        fd=sys.stdin.fileno();prev=termios.tcgetattr(fd)
        finished=threading.Event()
        def watch():
            while not finished.is_set():
                self.gpu=gpustat()
                try:self.backend=role(LOCAL)[0]=='siphon'
                except (OSError,RuntimeError):self.backend=False
                finished.wait(2)
        if not self.demo:threading.Thread(target=watch,daemon=True).start()
        old=[];size=(0,0)
        try:
            tty.setcbreak(fd)
            sys.stdout.write('\033[?1049h\033[?25l\033[2J')
            while not self.exiting:
                self.poll()
                w,h=shutil.get_terminal_size()
                frame=self.draw(w,min(h,58)).frame()
                if size!=(w,h):old=[];size=(w,h);sys.stdout.write('\033[2J')
                for i,r in enumerate(frame):
                    if i>=len(old) or r!=old[i]:sys.stdout.write(f'\033[{i+1};1H'+r)
                sys.stdout.flush();old=frame
                if select.select([fd],[],[],.13)[0]:
                    raw=os.read(fd,128)
                    if not raw:break
                    if raw.endswith(b'\x1b') or raw.endswith((b'\x1b[',b'\x1bO')):
                        if select.select([fd],[],[],.05)[0]:raw+=os.read(fd,128)
                    while raw:
                        if raw[:2] in [b'\x1b[',b'\x1bO'] and raw[2:3] in (b'A',b'B',b'C',b'D'):
                            k=['up','down','right','left'][raw[2]-65];raw=raw[3:]
                        else:
                            k={3:'ctrlc',9:'tab',10:'enter',13:'enter',27:'esc',8:'bs',127:'bs'}.get(raw[0],chr(raw[0]).lower() if raw[0]<128 else '')
                            raw=raw[1:]
                        if k:self.handle(k)
        finally:
            finished.set();termios.tcsetattr(fd,termios.TCSADRAIN,prev)
            sys.stdout.write('\033[0m\033[?25h\033[?1049l');sys.stdout.flush()

def api(port,token=None,n=0,timeout=5):
    path='chat/completions' if n else 'models'
    body=json.dumps({'model':ID,'messages':[{'role':'user','content':'Write a complete Python implementation of an LRU cache with tests.'}],
                     'max_tokens':n,'temperature':0,'stream':False}).encode() if n else None
    req=urllib.request.Request(f'http://127.0.0.1:{port}/v1/'+path,body,{'Content-Type':'application/json'})
    if token:req.add_header('Authorization','Bearer '+token)
    start=time.monotonic()
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=timeout) as r:
            obj=json.load(r)
    except urllib.error.HTTPError as e:
        if not token and e.code==401 and port!=LOCAL:return
        raise
    if not token and port!=LOCAL:fail('Шлюз пропустил запрос без ключа')
    if n:
        if not obj.get('choices'):fail('Нет ответа chat/completions')
        elapsed=time.monotonic()-start
        count=(obj.get('usage') or {}).get('completion_tokens')
        return f'{count} токенов за {elapsed:.2f} с · {count/elapsed:.1f} ток/с' if count else f'Ответ за {elapsed:.2f} с'
    if not any(m.get('id')==ID for m in obj.get('data',[])):fail('Другой Model ID')
def verify(port,chat=False):
    api(port)
    api(port,getkey())
    api(port,getkey('friend'))
    if chat:api(port,getkey(),16,180)

# Check listening socket ownership before adopting or stopping a process.
def listener(port,retry=True):
    inodes=set()
    for table in ('tcp','tcp6'):
        p=Path('/proc/net')/table
        if not p.exists():continue
        for line in p.read_text().splitlines()[1:]:
            fields=line.split()
            if fields[3]=='0A' and int(fields[1].split(':')[1],16)==port:inodes.add('socket:['+fields[9]+']')
    if not inodes:return None
    if len(inodes)>1:fail(f'На порту {port} несколько слушателей. Процессы не остановлены.')
    for p in Path('/proc').glob('[0-9]*'):
        try:
            for f in (p/'fd').iterdir():
                try: target=os.readlink(f)
                except OSError:continue
                if target in inodes:return int(p.name)
        except OSError:pass
    if retry:
        time.sleep(.1)
        return listener(port,False)
    fail(f'Порт {port} занят, владелец не определён')
def cmdline(pid):
    return (Path('/proc')/str(pid)/'cmdline').read_bytes().decode(errors='replace').strip('\0').split('\0')
def role(port):
    pid=listener(port)
    if not pid:return None,None
    cmd=cmdline(pid)
    p=Path('/proc')/str(pid)
    if port==LOCAL:
        bound=[row.split()[1].split(':')[0] for row in Path('/proc/net/tcp').read_text().splitlines()[1:]
               if row.split()[3]=='0A' and int(row.split()[1].split(':')[1],16)==LOCAL]
        if bound!=['0100007F']:return 'other',pid
    if port==LOCAL and (p/'exe').resolve() in (SOURCE_BIN.resolve(),PRE.resolve()) and 'serve' in cmd and str(D/MODEL) in cmd and str(D/DRAFT) in cmd:
        if '--kv' in cmd and cmd[cmd.index('--kv')+1]=='nvfp4' and '--streams' in cmd and '--context' in cmd:
            return 'siphon',pid
    if port==PUBLIC:
        if any(str(CTL/name) in cmd for name in ('manager.py','previous.py')) and '_gateway' in cmd:return 'gateway',pid
        if (p/'cwd').resolve()==(D/'public').resolve() and any(c in ('gateway-http.py',str(D/'public/gateway-http.py')) for c in cmd):
            return 'previous',pid
    return 'other',pid
def check_ports():
    for port in [LOCAL,PUBLIC]:
        kind,pid=role(port)
        if kind=='other':fail(f'Порт {port} занят другим процессом PID {pid}. Проверьте ss -ltnp. Ничего не остановлено.')
def terminate(port,expected):
    kind,pid=role(port)
    if kind!=expected:fail(f'Владелец порта {port} изменился. Отмена.')
    os.kill(pid,signal.SIGTERM)
    for _ in range(160):
        if not listener(port):return
        time.sleep(.2)
    fail(f'PID {pid} не освободил порт {port}')
def spawn(argv,env,log,cwd=D):
    allowed=('PATH','LD_LIBRARY_PATH','HOME','USER','LANG','LC_ALL','TMPDIR','XDG_CACHE_HOME','CUDA_VISIBLE_DEVICES',
             'NVIDIA_VISIBLE_DEVICES','NVIDIA_DRIVER_CAPABILITIES','CUDA_HOME','CUDA_PATH','CUDA_CACHE_PATH',
             'LD_PRELOAD','RUST_LOG','RUST_BACKTRACE','SSL_CERT_FILE','SSL_CERT_DIR','OMP_NUM_THREADS')
    with log.open('ab') as out:
        out.write(('\n--- '+datetime.datetime.now().isoformat()+' ---\n').encode())
        out.flush()
        return sp.Popen(argv,cwd=cwd,env={k:v for k,v in env.items() if k in allowed},
                     stdin=sp.DEVNULL,stdout=out,stderr=sp.STDOUT,start_new_session=True,close_fds=True)
def wait_api(p,port,log,seconds):
    until=time.monotonic()+seconds
    while time.monotonic()<until:
        if p.poll() is not None:fail(f'Код {p.returncode}. Журнал {log}\n'+tail(log))
        try:api(port,None if port==LOCAL else getkey(),timeout=2)
        except (OSError,ValueError):time.sleep(.4)
        else:
            if listener(port)!=p.pid:fail(f'Другой процесс занял {port}')
            return
    fail(f'Истекло ожидание порта {port}. Журнал {log}\n'+tail(log))
def discard(p):
    if p and p.poll() is None:
        p.terminate()
        try:p.wait(timeout=15)
        except sp.TimeoutExpired:pass
def start_model(card):
    kind,pid=role(LOCAL)
    if kind=='siphon':
        if '--vision' not in cmdline(pid):
            fail('Siphon запущен без Vision. Для включения выполните siphonctl restart.')
        api(LOCAL)
        return False
    if kind:fail('Локальный порт занят')
    if int(card[3])<18500:
        phase('Ожидание освобождения VRAM')
        for _ in range(30):
            time.sleep(1)
            card=gpu()
            if int(card[3])>=18500:break
    if int(card[3])<18500:fail('Недостаточно свободной VRAM. Проверьте nvidia-smi и остановите прежнюю модель.')
    for name in (MODEL,DRAFT):
        if not (D/name/'.verified-revision').exists():fail('Сначала выполните install')
    env=cuda_env(card)
    if BIN==PRE:
        version=command([BIN,'--version'],env=env,timeout=15)
        if not re.search(r'(?<![.0-9])0\.3\.1(?![.0-9])',version):fail('Ожидается Siphon 0.3.1')
    helptext=command([BIN,'serve','--help'],env=env,timeout=20)
    for f in ['--vision','--drafter','--kv','--streams','--context','--port']:
        if f not in helptext:fail('Отсутствует параметр '+f)
    cfg=config()
    argv=[BIN,'serve',D/MODEL,'--vision','--drafter',D/DRAFT,'--kv','nvfp4','--context',str(cfg['context']),
           '--streams',str(cfg['streams']),'--port',str(LOCAL)]
    if '--host' in helptext:argv.extend(['--host','127.0.0.1'])
    for attempt in (1,2):
        p=spawn(argv,env,ENGINE_LOG)
        try:
            wait_api(p,LOCAL,ENGINE_LOG,600)
            if role(LOCAL)!=('siphon',p.pid):fail('Нужна локальная привязка Siphon к 127.0.0.1')
            return True
        except BaseException as e:
            discard(p)
            if attempt==1 and p.returncode==-signal.SIGSEGV and isinstance(e,RuntimeError):
                time.sleep(3)
                if not listener(LOCAL):continue
            raise
def spawn_gateway(port,host):
    p=spawn([PYTHON,'-I',CTL/'manager.py','_gateway',str(port),host],system_env(),GW_LOG)
    try:
        wait_api(p,port,GW_LOG,20)
        return p
    except BaseException:
        discard(p)
        raise
def public_service():
    kind,pid=role(PUBLIC)
    if kind=='gateway' and live().get('version')==VERSION and live().get('profile')==config():
        verify(PUBLIC,True)
        return
    if kind not in (None,'previous','gateway'):fail('Порт 10100 занят сторонним процессом')
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        testport=s.getsockname()[1]
    temp=spawn_gateway(testport,'127.0.0.1')
    try:verify(testport,True)
    finally:discard(temp)
    old=D/'public'
    if kind=='gateway':
        with quiet_gateway():terminate(PUBLIC,'gateway')
    if kind=='previous':
        if not (old/'gateway-venv/bin/python').is_file():fail('Не найден Python прежнего шлюза. Работающий шлюз сохранён.')
        terminate(PUBLIC,'previous')
    p=None
    try:
        p=spawn_gateway(PUBLIC,'0.0.0.0')
        verify(PUBLIC)
    except BaseException:
        discard(p)
        if kind=='gateway' and not listener(PUBLIC) and (CTL/'previous.py').exists():
            spawn([PYTHON,'-I',CTL/'previous.py','_gateway',str(PUBLIC),'0.0.0.0'],system_env(),GW_LOG)
        if kind=='previous' and not listener(PUBLIC):
            spawn([old/'gateway-venv/bin/python','gateway-http.py',str(PUBLIC)],system_env(),old/'gateway.log',old)
            say('Запрошен возврат прежнего шлюза. Проверьте порт 10100.','221')
        raise
def stop():
    check_ports()
    for port,who in ((PUBLIC,'gateway'),(LOCAL,'siphon')):
        kind,pid=role(port)
        if kind=='previous':fail('Сначала выполните установку нового шлюза.')
        if kind==who:
            terminate(port,who)
            say(f'Остановлен {who} · PID {pid}')
            if who=='siphon':
                for _ in range(60):
                    if not (Path('/proc')/str(pid)/'exe').exists():break
                    time.sleep(.25)
def summary():
    print()
    say('◆  GLIMMER ONLINE     /     LOCAL API TEST PASSED','121')
    show_address()
    say('Ключи     siphonctl key   ·   siphonctl key friend','87')
    say('HTTP без шифрования. Внешний маршрут проверьте из OpenCode.','221')
    say('Статус    siphonctl status    ·   Тест    siphonctl bench','147')
    say('Панель    siphonctl           ·   Режимы  siphonctl profile','213')
    say('Журнал    siphonctl logs      ·   Стоп    siphonctl stop','147')
def main():
    p=argparse.ArgumentParser(description='Siphon · Glimmer Uncensored · Vast.ai')
    p.add_argument('action',nargs='?',default='install',choices='install start restart stop status logs bench key rotate address preview demo dashboard tui raw profile'.split())
    p.add_argument('who',nargs='?',choices=['owner','friend'],default='owner')
    p.add_argument('--ip',help='Внешний IPv4 Vast')
    p.add_argument('--port',type=int,help='Внешний порт, соответствующий 10100/tcp')
    p.add_argument('--streams','--batch',type=int)
    p.add_argument('--context',type=int)
    p.add_argument('--output',type=int)
    p.add_argument('--preset',type=str.lower,choices=[n.lower() for n,_,_ in PROFILES])
    args=p.parse_args()
    a=args.action
    if a=='demo':return Panel(True).run()
    if a=='preview':
        header()
        with step('Демонстрация оформления',1):time.sleep(.9)
        say('Предпросмотр · Сервер не изменён','121')
        return
    if os.geteuid()!=0:fail('Запустите от root на Ubuntu Server')
    if a in ['dashboard','tui']:return Panel().run()
    if a=='logs':return pretty_logs()
    if a=='raw':
        files=[x for x in [ENGINE_LOG,GW_LOG,D/'siphon.log'] if x.exists()]
        if not files:files=[LOG]
        os.execvp('tail',['tail','-n','25','-F',*map(str,files)])
    lock=(CTL/'operation.lock').open('a')
    try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError:fail('Уже идёт другая операция. Журнал '+str(LOG))
    if a=='key':
        print(getkey(args.who))
        return
    if a=='rotate':
        newkey(args.who)
        say('Новый ключ '+args.who+' · обновите его в клиенте','121')
        print(getkey(args.who))
        return
    header()
    if a=='profile':
        cfg=config()
        if args.preset is None and all(x is None for x in [args.streams,args.context,args.output]):
            say('Сейчас  '+describe(cfg))
            for name,n,c in PROFILES:say('  '+describe(setting(n,c)))
            say('siphonctl profile --preset duo   или   --batch 4 --context 210000 --output 32768')
            return
        if args.preset:
            _,n,c=next(t for t in PROFILES if t[0].lower()==args.preset)
            cfg.update(streams=n,context=c)
        for k in ['streams','context','output']:
            if getattr(args,k) is not None:cfg[k]=getattr(args,k)
        return apply_profile(setting(**cfg))
    if any(x is not None for x in [args.streams,args.context,args.output,args.preset]):fail('Для выбора режима используйте siphonctl profile')
    if a=='address':
        write(STATE,json.dumps(endpoint(args)))
        show_address()
        return
    if a=='status':
        say('Siphon · '+('готовый бинарник' if BIN==PRE else 'локальная сборка'))
        for port in [LOCAL,PUBLIC]:
            kind,pid=role(port)
            if kind=='siphon':
                vision='--vision' in cmdline(pid)
                say('Vision · --vision включён' if vision else 'Vision · выключен','121' if vision else '221')
            say(f'{port}   {kind} · PID {pid}' if pid else f'{port}   выключен','121' if pid else '221')
        show_address()
        say(command(['nvidia-smi','--query-gpu=name,memory.used,memory.free,utilization.gpu','--format=csv,noheader']))
        api(LOCAL)
        verify(PUBLIC)
        say('Проверка модели и авторизации пройдена','121')
        return
    if a=='bench':
        verify(PUBLIC)
        for n in [32,384]:
            with step('Разогрев' if n==32 else 'Генерация через шлюз'):
                result=api(PUBLIC,getkey(),n,300)
            say(result+' · с учётом задержки','147')
        return
    if a in ['stop','restart']:
        with quiet_gateway():stop()
        if a=='stop':return
    install=a=='install'
    addr=endpoint(args)
    say('HTTP   0.0.0.0:10100   →   127.0.0.1:18080   ·   без TLS','221')
    if install:say('Подробности в '+str(LOG),'110')
    with step('GPU и свободные порты',1 if install else 0):
        card=gpu()
        check_ports()
        running=bool(role(LOCAL)[0])
        old=role(PUBLIC)[0]=='previous'
    say(f'{card[1]}   ·   {card[2]}   ·   свободно {card[3]} MiB','147')
    if install:
        if running:
            cmd=cmdline(role(LOCAL)[1])
            write(PROFILE,json.dumps(setting(cmd[cmd.index('--streams')+1],cmd[cmd.index('--context')+1],config()['output'])))
        elif not PROFILE.exists():write(PROFILE,json.dumps(setting()))
        env=system_env()
        with step('Ubuntu и изолированное окружение Python',2):packages(env)
        with step('Siphon 0.3.1 · бинарник или сборка',3):
            prepare_engine(env)
        with step('CUDA · NVRTC 13',4):
            prepare_runtime(card,env)
        (CTL/'transfer').unlink(missing_ok=True)
        with step('Uncensored NVFP4 и DFlash-2 · загрузка и SHA-256',5):
            if running:
                phase('Использую загруженные веса')
                for name in (MODEL,DRAFT):
                    if not (D/name/'.verified-revision').exists():fail('Нет отметки проверки '+name)
            else:
                phase('Проверка файлов Hugging Face')
                run(PYTHON,'-I',CTL/'manager.py','_weights',env=env)
        if running:say('Движок уже работает. Используются ранее проверенные веса.','147')
        for who in ['owner','friend']:
            if not (CTL/(who+'.key')).is_file():newkey(who)
            getkey(who)
        write(LAUNCH,'#!/bin/sh\nif [ "$#" = 0 ]; then set -- dashboard; fi\nexec /usr/bin/python3 -I '+str(CTL/'manager.py')+' "$@"\n',0o700)
    write(STATE,json.dumps(addr))
    with step('Siphon · NVFP4 KV · DFlash-2',6 if install else 0):
        fresh=install_start(card,env) if install else start_model(card)
    try:
        with step('Шлюз OpenAI · тест генерации и защита ключом',7 if install else 0):
            public_service()
        with step('Проверка /v1/models · 401 без ключа, 200 с ключом',8 if install else 0):
            verify(PUBLIC)
    except BaseException:
        if fresh and not listener(PUBLIC) and role(LOCAL)[0]=='siphon':terminate(LOCAL,'siphon')
        raise
    summary()
    if install:
        if old:say('Прежний HTTP-шлюз заменён. Обновите API-ключ в OpenCode.','221')
        if sys.stdout.isatty() and (old or not running):say('API KEY   '+getkey(),'213')
        else:say('Для просмотра ключа выполните siphonctl key')
        say('Другу передайте только адрес, модель и вывод siphonctl key friend','147')
if __name__=='__main__':
    try:
        if sys.argv[1:2]==['_weights']:weights()
        elif sys.argv[1:2]==['_gateway']:gateway(int(sys.argv[2]),sys.argv[3])
        else:main()
    except KeyboardInterrupt:sys.exit(130)
    except Exception as e:
        print(color('  ×  '+str(e),'203'),file=sys.stderr,flush=True)
        sys.exit(1)
__SIPHON_PYTHON__
/usr/bin/python3 -I -c 'import sys; assert sys.version_info >= (3,10), "Нужна Ubuntu 22.04+ с Python 3.10+";compile(open(sys.argv[1]).read(),sys.argv[1],"exec")' "$work/manager.tmp"
if [[ -f "$work/manager.py" ]] && ! cmp -s "$work/manager.py" "$work/manager.tmp"; then
  cp -p "$work/manager.py" "$work/previous.py"
fi
mv -f "$work/manager.tmp" "$work/manager.py"
/usr/bin/python3 -I "$work/manager.py" "$@"
