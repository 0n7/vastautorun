"""Controller for a single Vast instance. No generic shell or Telegram-supplied command lines."""
import contextlib
import fcntl
import importlib.util
import ipaddress
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from telegram_ui import BotError, Telegram, STEPS, PRESETS, MODEL, btn, code, profile, send, sync_commands, view, setup_demo

ROOT=Path(__file__).resolve().parent
HOME=Path('/workspace/siphon-uncensored/aurora')
STORE=ROOT/'state'
CTL='/usr/local/bin/siphonctl'
ACTIONS={'start':'Запустить модель','stop':'Остановить модель','restart':'Перезапустить модель',
         'bench':'Проверить скорость','rotate':'Заменить ключ группы','install':'Повторить установку'}
def env(name,default=''):
    return os.environ.get(name,default).strip()
def log(message):
    print(time.strftime('%Y-%m-%d %H:%M:%S',time.gmtime()),message,flush=True)
def read(path,fallback):
    try:return json.loads(path.read_text())
    except (OSError,ValueError):return fallback
def save(path,data):
    tmp=path.with_suffix('.new')
    tmp.write_text(json.dumps(data))
    tmp.replace(path)
def last_lines(path):
    try:
        with path.open('rb') as f:
            f.seek(max(0,path.stat().st_size-24000))
            return f.read().decode(errors='replace').splitlines()
    except OSError:return []
def parse_config(values):
    if len(values)!=3 or any(not re.fullmatch('[0-9]{1,7}',v) for v in values):raise ValueError
    n,c,o=map(int,values)
    if not (1<=n<=128 and 2048<=c<=1048576 and 0<=o<c):raise ValueError
    return dict(streams=n,context=c,output=o)
def route(update,group,owner,username):
    cq=update.get('callback_query',{})
    msg=cq.get('message',{}) if cq else update.get('message',{})
    sender=cq.get('from',{}) if cq else msg.get('from',{})
    chat=msg.get('chat',{})
    who=sender.get('id')
    if not who or sender.get('is_bot') or msg.get('sender_chat') or msg.get('via_bot'):return None
    if chat.get('id')==group and chat.get('type') in ('group','supergroup'):admin=False
    elif chat.get('type')=='private' and chat.get('id')==owner and who==owner:admin=True
    else:return None
    if cq:return admin,cq.get('data',''),[],msg.get('message_id')
    if not msg.get('text','').startswith('/'):return None
    parts=msg['text'].split()
    cmd,_,target=parts[0][1:].partition('@')
    if target and target.lower()!=username.lower():return None
    if cmd not in (['start','status','help','api']+(['config','control','rotate','bench','demo'] if admin else [])):return None
    return admin,{'start':'home','status':'home','bench':'ask.bench','rotate':'ask.rotate'}.get(cmd,cmd),parts[1:],None

def instance():
    value=env('CONTAINER_ID') or env('VAST_CONTAINERLABEL') or env('HOSTNAME')
    return re.sub('[^A-Za-z0-9.-]','',value)[:28] or 'GPU'

def install_progress(lines,start,first,rc=None):
    times=[]
    n=0
    details=['Подготовка установщика','Проверка RTX 5090 и портов','Подготовка окружения Python',
             'Проверка исходников Siphon','Подключение NVRTC','Чтение индекса весов',
             'Загрузка модели в VRAM','Пробный запрос к модели','Проверка ключей и API']
    detail=details[0]
    for line in lines:
        m=re.match(r'^\s*([◇✓×])\s+0([1-8])/08\s+',line)
        if m:
            n=int(m[2])
            detail=details[n]
            if m[1]=='✓':
                seconds=re.search(r'([0-9.]+) s\s*$',line)
                times.append(float(seconds[1]) if seconds else 0)
                detail='Этап завершён'
        elif line.startswith('::glimmer::'):
            detail=line[11:][:48]
    p=dict(stage=n,completed=len(times),times=times,first=first,failed=rc not in (None,0),
           elapsed=max(0,int(time.monotonic()-start)),detail=detail)
    if n==5 and len(times)<5 and rc is None:
        data=read(HOME/'transfer',{})
        folder=data.get('folder','')
        if folder in ('Muse-Glimmer-1.5-30B-Uncensored-NVFP4','Muse-Glimmer-1.5-30B-NVFP4-assistant') and data.get('bytes',0)>0:
            root=HOME.parent/folder
            total=data['bytes']
            current=data.get('verified',0)
            verify=data.get('mode')=='SHA-256'
            if not verify:
                current=0
                for f in [*root.glob('model*.safetensors'),*root.glob('.cache/huggingface/download/*.incomplete')]:
                    try:
                        stat=f.stat()
                        current+=min(stat.st_size,stat.st_blocks*512)
                    except OSError:pass
            current=min(total,current)
            label='Glimmer 30B' if data['label']=='30B' else 'DFlash-2'
            p.update(detail=label+(' · проверка SHA-256' if verify else ' · загрузка'),
                     amount=('' if verify else '≈ ')+f'{current/2**30:.2f} / {total/2**30:.2f} GiB',
                     ratio=current/total)
    if p['failed']:
        p['detail']='Сбой · '+(STEPS[n-1] if n else 'подготовка')
    elif rc==0:p['detail']='Локальный API проверен'
    return p

class Service:
    def __init__(self):
        self.boot_start=time.monotonic()
        self.report=None
        self.first=not (STORE/'installed.json').exists()
        self.busy=''
        self.result=''
        self.generation=0
        self.wanted=True
        self.manager=None
        self.meter=None
        self.guard=threading.RLock()
        self.public_ip=env('GLIMMER_IP') or env('PUBLIC_IPADDR')
        self.port=env('GLIMMER_PORT') or env('VAST_TCP_PORT_10100')
        if self.public_ip:
            try:self.public_ip=str(ipaddress.IPv4Address(self.public_ip))
            except ValueError:self.public_ip=''
        if not self.port.isdigit() or not 0<int(self.port)<=65535:self.port=''
        self.last_gpu=0
        self.gpu={}
        self.last_check=0
        self.alive=False
    def load(self):
        if not self.manager and (HOME/'manager.py').exists():
            spec=importlib.util.spec_from_file_location('glimmer_manager',HOME/'manager.py')
            module=importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            self.manager=module
            self.meter=module.Meter()
    def launch(self,action,params=None):
        with self.guard:
            if self.busy:raise RuntimeError('Дождитесь завершения текущей операции.')
            if action not in ACTIONS and action!='profile':raise ValueError
            if action!='install' and not Path(CTL).is_file():raise RuntimeError('Сначала повторите установку.')
            if action=='install':
                argv=['/bin/bash',str(ROOT/'glimmer-kawaii.sh'),'install']
                if self.public_ip:argv.extend(['--ip',self.public_ip])
                if self.port:argv.extend(['--port',self.port])
            elif action=='profile':
                cfg=parse_config([str(params[k]) for k in ('streams','context','output')])
                argv=[CTL,'profile','--batch',str(cfg['streams']),'--context',str(cfg['context']),'--output',str(cfg['output'])]
            elif action=='rotate':argv=[CTL,'rotate','friend']
            else:argv=[CTL,action]
            if action=='install':
                self.first=not (STORE/'installed.json').exists()
                self.report=None
                self.boot_start=time.monotonic()
                (STORE/'action.log').write_text('')
            self.busy=action
            self.result=''
            self.generation+=1
            threading.Thread(target=self.run,args=(action,argv),daemon=True).start()
    def run(self,action,argv):
        rc=1
        try:
            safe={k:v for k,v in os.environ.items() if not k.startswith(('TG_','TELEGRAM_','GITHUB_','VAST_API_'))}
            safe.update(PYTHONUNBUFFERED='1',NO_COLOR='1')
            safe['GLIMMER_EVENTS']='1'
            if action=='install':
                (STORE/'action.log').write_text('::glimmer::Ожидание драйвера NVIDIA\n')
                for _ in range(30):
                    if shutil.which('nvidia-smi') and subprocess.run(['nvidia-smi','-L'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=8,env=safe).stdout.strip():break
                    time.sleep(2)
            with (STORE/'action.log').open('w') as out:
                rc=subprocess.call(argv,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL if action=='rotate' else out,
                                   stderr=subprocess.STDOUT,cwd=ROOT,env=safe)
            log(f'{action} exit={rc}')
        except Exception as e:log(type(e).__name__)
        finally:
            with self.guard:
                self.result={'install':'Установка завершена.','start':'Модель запущена.','restart':'Модель перезапущена.',
                             'profile':'Профиль применён. Обновите контекст в OpenCode.'}.get(action,'Готово') if rc==0 else 'Операция не завершилась. См. action.log на сервере.'
                if rc==0:
                    if action=='stop':self.wanted=False;self.result='Модель остановлена. Аренда Vast продолжается.'
                    if action in ('start','install','restart','profile'):self.wanted=True
                    if action=='rotate':self.result='Ключ группы заменён. Откройте /api.'
                    if action=='bench':
                        for line in last_lines(STORE/'action.log'):
                            found=re.search(r'([0-9.]+) ток/с',line)
                            if found:self.result='Бенчмарк · '+found[1]+' ток/с с задержкой'
                if rc and any('восстановлен' in v for v in last_lines(STORE/'action.log')):self.result='Включён прежний профиль.'
                if rc and any('активные запросы' in v for v in last_lines(STORE/'action.log')):self.result='Идёт генерация. Попробуйте позже.'
                if action=='install':
                    self.manager=None;self.meter=None
                    self.report=install_progress(last_lines(STORE/'action.log'),self.boot_start,self.first,rc)
                    if rc==0:
                        self.wanted=True
                        with contextlib.suppress(OSError):save(STORE/'installed.json',{'at':int(time.time())})
                self.busy=''
                self.last_check=0
                self.generation+=1
    def snapshot(self,force=False):
        with self.guard:
            phase='Остановлено' if not self.wanted else 'API не отвечает'
            if self.busy:phase='Выполняется · '+ACTIONS.get(self.busy,'Смена профиля')
            cfg=read(HOME/'profile.json',dict(streams=1,context=524288,output=0))
            s=dict(**cfg,ip=self.public_ip,port=self.port,ok=False,phase=phase,instance=instance())
            if self.busy=='install':
                s['install']=install_progress(last_lines(STORE/'action.log'),self.boot_start,self.first)
                return s
            if self.report:
                s['report']=self.report
                if self.report['failed']:s['install']=self.report
            try:
                self.load()
                m=self.manager
                if not m:return s
                telemetry=m.live()
                s.update(jobs=len(telemetry.get('rows',[])),queue=telemetry.get('waiting',0))
                if force or time.monotonic()-self.last_check>7:
                    self.alive=False
                    if m.role(m.PUBLIC)[0]=='gateway' and m.role(m.LOCAL)[0]=='siphon':
                        m.api(m.PUBLIC,m.getkey('friend'),timeout=3)
                        self.alive=True
                    self.last_check=time.monotonic()
                s['ok']=bool(self.alive and telemetry)
                if s['ok']:s['key']=m.getkey('friend')
                self.meter.tick()
                s.update(count=self.meter.n,received=self.meter.inp,sent=self.meter.out,tps=self.meter.avg)
                if time.monotonic()-self.last_gpu>8:
                    g=m.gpustat()
                    if g:self.gpu=dict(zip(('used','total','busy','temp','power'),g))
                    self.last_gpu=time.monotonic()
                s.update(self.gpu)
            except Exception as e:log('health '+type(e).__name__)
            return s

class Controller:
    def __init__(self,api,group,owner,username,service):
        self.api,self.group,self.owner,self.username,self.svc=api,group,owner,username,service
        self.pending={}
        self.session=secrets.token_hex(4)
        self.cool={}
        self.board_key=f'{group}/{username}/{instance()}'
        saved=read(STORE/'board.json',{})
        self.board=saved.get(self.board_key) or saved.get(str(group))
        self.update_at=0
        self.last=None
        self.notice=-1
        self.last_sent=0
    def card(self,force=False):
        now=time.monotonic()
        generation=self.svc.generation
        s=self.svc.snapshot()
        p=s.get('install') or {}
        running=bool(p and not p['failed'])
        current=(generation,s['ok'],p.get('stage'),p.get('completed'),p.get('detail'),p.get('amount'),p.get('failed'),s['ip'],s['port'],s['streams'],s['context'],s['output'])
        due=(now-self.last_sent >= (15 if running else 180)) and (running or s['ok'])
        if force or ((self.last!=current or due) and (now>=self.update_at or self.last is None or generation!=self.last[0])):
            msg=send(self.api,self.group,view(s,prefix=self.session),self.board)
            self.board=msg['message_id']
            save(STORE/'board.json',{self.board_key:self.board})
            self.last=current;self.update_at=now+4;self.last_sent=now
        if self.svc.result and self.notice!=generation and not self.svc.busy:
            self.notice=generation
            send(self.api,self.owner,view(s,'home',True,prefix=self.session,note=self.svc.result))
    def confirm(self,action,cfg=None):
        nonce=secrets.token_hex(6)
        self.pending={nonce:(time.monotonic()+75,action,cfg)}
        title=ACTIONS.get(action,'Изменить профиль')
        summary=code(profile(cfg))+'\n\n' if cfg else ''
        warn={'rotate':'Старый групповой ключ перестанет работать.','bench':'Будут отправлены два тестовых запроса.',
              'stop':'Аренда Vast продолжит тарифицироваться.','install':'Будет проверена установка и перезапущен шлюз.',
              'start':'Запустить модель и проверить API?'}.get(action,'API будет недоступен во время перезапуска.')
        return dict(text='<b>GLIMMER  /  '+title+'?</b>\n\n'+summary+warn+'\nПодтверждение действует 75 секунд.',parse_mode='HTML',
                    reply_markup={'inline_keyboard':[[btn('✓ Подтвердить',self.session+':go.'+nonce),btn('Отмена',self.session+':cancel')]]})
    def event(self,u):
        cq=u.get('callback_query',{})
        r=route(u,self.group,self.owner,self.username)
        if cq:
            with contextlib.suppress(BotError):
                self.api('answerCallbackQuery',callback_query_id=cq['id'],text='Открываю…' if r else 'Нет доступа')
        if not r:return
        admin,action,args,mid=r
        chat=self.owner if admin else self.group
        if not admin:
            uid=(cq or u.get('message',{})).get('from',{}).get('id')
            if time.monotonic()<self.cool.get(uid,0):return
            self.cool[uid]=time.monotonic()+1.5
        if cq:
            prefix,_,action=action.partition(':')
            if prefix=='demo':
                allowed=['home','api','help','report']+(['config','control'] if admin else [])
                tab=action if action in allowed else 'home'
                send(self.api,chat,view(setup_demo() if tab=='report' else {},tab,admin,True,'demo',note='Для настоящей панели отправьте /start.'),mid)
                return
            if prefix!=self.session:
                if mid!=self.board:mid=None
                action='home'
        if not admin and action not in ('home','api','help','report'):return
        if mid==self.board and action!='home':mid=None
        s=self.svc.snapshot(force=action in ('home','api'))
        if not admin and action=='home' and self.board and (mid==self.board or (mid is None and s.get('install'))):
            self.card(force=True)
            return
        note=''
        page=None
        if action=='report':
            s['install']=s.get('report') or s.get('install')
            if not s['install']:action='home'
            else:page=view(s,'report',admin,prefix=self.session)
        if action=='demo':page=view({},'home',True,True,'demo')
        elif action=='config' and args:
            try:page=self.confirm('profile',parse_config(args))
            except ValueError:note='Формат /config 2 524288 32768 · 1–128 потоков, 2048–1048576 контекст, ответ меньше контекста.'
        elif action.startswith('pick.') and action[5:] in PRESETS:
            n,c=PRESETS[action[5:]]
            page=self.confirm('profile',dict(streams=n,context=c,output=s['output'] if s['output']<c else 0))
        elif action.startswith('ask.') and action[4:] in ACTIONS:page=self.confirm(action[4:])
        elif action.startswith('go.'):
            rec=self.pending.pop(action[3:],None)
            if not rec or rec[0]<time.monotonic():note='Подтверждение устарело. Выберите действие заново.'
            else:
                try:
                    self.svc.launch(rec[1],rec[2])
                    note='Принято. Результат отправлю сюда.'
                except RuntimeError as e:note=str(e)
            action='control'
        elif action=='cancel':
            self.pending.clear()
            action='home'
        if page is None:
            if action not in ('home','api','help','control','config'):return
            page=view(s,action,admin,prefix=self.session,note=note)
        send(self.api,chat,page,mid)

def main():
    os.umask(0o077)
    STORE.mkdir(exist_ok=True,mode=0o700)
    lock=(STORE/'run.lock').open('a')
    try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError:return
    token=os.environ.pop('TG_BOT_TOKEN','').strip()
    group=int(env('TG_GROUP_ID','0'));owner=int(env('TG_ADMIN_ID','0'))
    if not token or group>=0 or owner<=0:raise SystemExit('Set TG_BOT_TOKEN, TG_GROUP_ID and TG_ADMIN_ID')
    service=Service()
    # Give Telegram the first status before the installer. Continue even if Telegram is down.
    api=Telegram(token)
    service.busy='install'
    (STORE/'action.log').write_text('')
    def initiate():
        with service.guard:
            if service.generation==0:
                service.busy=''
                service.launch('install')
    fallback=threading.Timer(20,initiate)
    fallback.daemon=True
    fallback.start()
    while True:
        try:
            me=api('getMe')
            room=api('getChat',chat_id=group)
            if room['type'] not in ('group','supergroup') or room['id']!=group:raise SystemExit('Check TG_GROUP_ID')
            if api('getWebhookInfo').get('url'):raise SystemExit('Bot has a webhook. Stop the previous deployment first.')
            break
        except BotError as e:
            log(e)
            time.sleep(max(20,e.wait))
    ctl=Controller(api,group,owner,me['username'],service)
    try:ctl.card(force=True)
    except BotError as e:log(e)
    finally:
        fallback.cancel()
        initiate()
    try:sync_commands(api,group,owner,clean=env('TG_CLEAN_COMMANDS')=='1')
    except BotError as e:log(e)
    offset=read(STORE/'offset.json',{}).get(str(me['id']),0)
    started=int(time.time())
    while True:
        try:
            try:ctl.card()
            except BotError as e:
                if e.code==429:raise
                log(e)
            events=api('getUpdates',offset=offset,timeout=2 if service.busy=='install' else 5,allowed_updates=['message','callback_query'])
            for event in events:
                offset=event['update_id']+1
                save(STORE/'offset.json',{str(me['id']):offset})
                if event.get('message',{}).get('date',started)<started-60:continue
                try:ctl.event(event)
                except BotError as e:log(e)
                except Exception as e:log('event '+type(e).__name__)
        except BotError as e:
            log(e)
            if e.code==409:raise SystemExit('Another bot poller detected. Run only one instance.')
            time.sleep(max(e.wait,5))
        except Exception as e:
            log('loop '+type(e).__name__)
            time.sleep(5)
if __name__=='__main__':main()
