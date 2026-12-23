"""Glimmer · Telegram Bot API client, scoped commands, and public/owner views."""
import html
import json
import time
import urllib.request
import urllib.error
from datetime import datetime, timezone

MODEL = 'muse-glimmer-1.5-30b'
PRESETS = {'solo':(1,524288),'duo':(2,524288),'swarm':(4,210000),
           'team':(8,131072),'long':(1,1048576),'light':(2,65536)}
PUBLIC = [('start','Панель Glimmer'),('status','Состояние инстанса'),
          ('api','Адрес и ключ группы'),('help','Подключение OpenCode')]
ADMIN = PUBLIC + [('config','Профили и лимиты'),('control','Управление моделью'),
                  ('bench','Тест скорости'),('rotate','Заменить ключ группы'),
                  ('demo','Предпросмотр панелей')]
STEPS=('GPU и порты','Зависимости','Установка Siphon','CUDA и NVRTC',
       'Веса и SHA-256','Запуск модели','Генерация','API и ключи')
def duration(seconds):
    t=max(0,int(seconds))
    return f'{t//3600:d}:{t//60%60:02}:{t%60:02}' if t>=3600 else f'{t//60:02}:{t%60:02}'
def multipart(data,photo):
    import secrets
    sep='glimmer'+secrets.token_hex(16)
    chunks=[]
    for key,val in data.items():
        if not isinstance(val,str):val=json.dumps(val,ensure_ascii=False)
        chunks.append(f'--{sep}\r\nContent-Disposition: form-data; name="{key}"\r\n\r\n{val}\r\n'.encode())
    chunks.append(f'--{sep}\r\nContent-Disposition: form-data; name="frame"; filename="glimmer.png"\r\nContent-Type: image/png\r\n\r\n'.encode())
    chunks.extend([photo,f'\r\n--{sep}--\r\n'.encode()])
    return b''.join(chunks),'multipart/form-data; boundary='+sep
class BotError(Exception):
    def __init__(self,method,code,reason,wait=0):
        self.code=code
        self.wait=wait
        super().__init__(f'{method} · {code} · {reason}')

class Telegram:
    def __init__(self,token):
        self.token=token
    def __call__(self,method,**data):
        url='https://api.telegram.org/bot'+self.token+'/'+method
        photo=data.pop('_png',None)
        body,mime=multipart(data,photo) if photo else (json.dumps(data).encode(),'application/json')
        req=urllib.request.Request(url,body,{'Content-Type':mime})
        try:
            try:
                response=urllib.request.urlopen(req,timeout=data.get('timeout',0)+18)
            except urllib.error.HTTPError as exc:
                response=exc
            with response:
                obj=json.load(response)
        except Exception as error:
            raise BotError(method,0,type(error).__name__) from None
        if obj.get('ok'):return obj['result']
        msg=obj.get('description','').replace(self.token,'***')[:130]
        raise BotError(method,obj.get('error_code',0),msg,obj.get('parameters',{}).get('retry_after',0))

def sync_commands(api,group,admin,clean=False):
    """Overwrite command sets, including the more specific RU/EN overrides."""
    scopes=[{'type':x} for x in ('default','all_private_chats','all_group_chats','all_chat_administrators')]
    room={'type':'chat','chat_id':group}
    owner={'type':'chat','chat_id':admin}
    scopes.extend([room,owner,{'type':'chat_administrators','chat_id':group},
                   {'type':'chat_member','chat_id':group,'user_id':admin}])
    warnings=[]
    if clean:
        for scope in scopes:
            for lang in ('','ru','en'):
                if not lang and scope in [scopes[0],room,owner]:continue
                try:api('deleteMyCommands',scope=scope,language_code=lang)
                except BotError as e:
                    if e.code!=400:raise
                    warnings.append((scope['type'],lang))
    for scope,items in ((scopes[0],PUBLIC),(room,PUBLIC),(owner,ADMIN)):
        api('setMyCommands',scope=scope,commands=[dict(command=c,description=d) for c,d in items])
    api('setChatMenuButton',menu_button={'type':'commands'})
    api('setChatMenuButton',chat_id=admin,menu_button={'type':'commands'})
    return warnings

def btn(t,action):return {'text':t,'callback_data':action}
def copy(t,value):return {'text':t,'copy_text':{'text':str(value)}}
def code(x):return '<code>'+html.escape(str(x))+'</code>'
def num(n):return f'{int(n):,}'.replace(',',' ')
def demo_data():
    return dict(ok=True,gpu='RTX 5090',used=18464,total=32607,temp=58,busy=74,
                jobs=1,queue=0,streams=2,context=524288,output=32768,tps=175.7,
                received=22542,sent=4338,count=12,ip='192.0.2.42',port=40172,
                key='demo-only-not-a-real-api-key',instance='DEMO',phase='Готово')
def profile(s):
    return f"B{s['streams']}  ·  {num(s['context'])} ctx  ·  ответ {num(s['output']) if s['output'] else 'авто'}"
def setup_demo(stage=5,elapsed=194):
    s=demo_data()
    s.update(ok=False,phase='Установка',install=dict(stage=stage,completed=stage-1,
        elapsed=elapsed,failed=False,first=True,detail='Glimmer 30B · загрузка',
        amount='10.6 / 16.2 GiB',ratio=.65,times=[2,25,110,4][:stage-1]))
    return s
def render(s,tab='home',demo=False):
    """One 3x phone-width panel, generated in memory. Never draw credentials."""
    from PIL import Image,ImageFont,ImageDraw
    from io import BytesIO
    from functools import lru_cache
    bg='#171722'; panel='#1d1e2c'; rule='#393b53'; white='#ecedff'
    dim='#a1a6c5'; blue='#83b6ff'; accent='#b1a2fc'; green='#8ce6b3'; amber='#ffc381'; red='#ff8998'
    progress=s.get('install') if tab in ('home','status','report') else None
    n=progress['stage'] if progress else 0
    view_name={'config':'Профили','control':'Управление','help':'OpenCode','api':'Доступ к API','report':'Журнал'}
    name='Запуск' if progress else view_name.get(tab,'Обзор')
    h= (456+65*n if progress else
        826 if tab in ('home','status') else 724 if tab=='config' else 478)
    im=Image.new('RGB',(1080,h),bg)
    d=ImageDraw.Draw(im)
    @lru_cache(None)
    def font(size,bold):
        return ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSansMono'+('-Bold' if bold else '')+'.ttf',size)
    def t(x,y,value,c=white,size=34,b=False,end=False,limit=0):
        f=font(size,b)
        value=str(value)
        if limit and d.textlength(value,font=f)>limit:
            value=value[:max(1,int(limit/d.textlength('0',font=f))-1)]+'…'
        d.text((x,y),value,fill=c,font=f,anchor='rm' if end else 'lm')
    def hr(y):d.line((52,y,1026,y),fill=rule,width=2)
    def box(y,bottom,title):
        d.rounded_rectangle((50,y,1028,bottom),radius=12,fill=panel,outline=rule,width=2)
        d.rectangle((78,y-4,102+len(title)*20,y+5),fill=bg)
        t(91,y,title,accent,30,True)
    def meter(x,y,w,r,c):
        d.rectangle((x,y,x+w,y+13),fill=rule)
        if r>0:d.rectangle((x,y,x+int(w*min(1,r)),y+13),fill=c)
    def row(y,title,val,c=white):
        t(91,y,title,dim,34)
        t(981,y,val,c,35,True,True,600)
    t(50,57,'GLIMMER',white,41,True)
    t(253,57,'/',dim,34)
    t(298,57,name,blue,35,True)
    t(1027,57,'DEMO   /   VAST' if demo else 'VAST  /  '+str(s.get('instance') or 'GPU'),dim,29,False,True,350)
    hr(106)
    if progress:
        p=progress
        done=p['completed']
        col=red if p['failed'] else green if done==8 else blue
        title='Ошибка запуска' if p['failed'] else 'Запуск завершён' if done==8 else 'Первый запуск' if p['first'] else 'Запуск инстанса'
        t(50,168,title,white,47,True)
        t(1026,168,duration(p['elapsed']),col,43,True,True)
        for i in range(8):
            x=52+123*i
            d.rectangle((x,223,x+112,237),fill=green if i<done else col if i==n-1 else rule)
        for i in range(n):
            y=301+i*65
            current=i>=done
            t(52,y,f'{i+1:02}',dim,30)
            t(138,y,('×' if p['failed'] else '›') if current else '✓',col if current else green,42,True)
            t(200,y,STEPS[i],white if current else dim,36,current)
            if current:value='Сбой' if p['failed'] else 'В работе'
            else:value=duration(p['times'][i]) if i<len(p['times']) else 'OK'
            t(1025,y,value,col if current else green,32,False,True)
        y=286+65*n
        hr(y)
        t(52,y+51,p['detail'],col,33,True,limit=970)
        if p.get('amount'):
            meter(52,y+107,480,p.get('ratio',0),col)
            t(1025,y+113,p['amount'],white,33,False,True)
        else:t(52,y+111,f"{done}/8 этапов   ·   Siphon / NVFP4",dim,30)
    else:
        ok=s.get('ok')
        status='В сети' if ok else s.get('phase','Ожидание')
        col=green if ok else amber
        d.ellipse((53,154,74,175),fill=col)
        t(98,165,status,col,37,True,limit=610)
        t(1026,165,'RTX 5090',white,34,True,True)
        if tab in ('home','status'):
            box(248,495,'Генерация')
            row(318,'Скорость',f"{s['tps']:.1f} ток/с" if s.get('count') else '—',green)
            row(383,'Потоки',f"{s.get('jobs',0)} / {s['streams']}  ·  очередь {s.get('queue',0)}")
            row(448,'Контекст',num(s['context']),blue)
            box(558,775,'Устройство')
            if s.get('total'):
                row(624,'VRAM',f"{s['used']/1024:.1f} / {s['total']/1024:.1f} GiB")
                meter(92,672,888,s['used']/s['total'],accent)
                t(92,733,f"GPU {s['busy']}%",dim,32)
                t(978,733,f"{s['temp']} °C",amber,32,True,True)
            else:t(91,657,'Нет данных GPU',dim)
        elif tab=='config':
            box(245,485,'Текущий профиль')
            row(309,'Потоки',s['streams'],blue)
            row(373,'Контекст',num(s['context']))
            row(437,'Лимит ответа',num(s['output']) if s['output'] else 'Авто')
            t(53,559,'/config 2 524288 32768',blue,38,True)
            t(53,631,'Потоки   Контекст   Лимит ответа',dim,33)
        else:
            box(243,423,'Модель')
            t(91,308,MODEL,white,36,True)
            t(91,375,'Siphon  /  NVFP4  /  DFlash-2',blue,33)
    stream=BytesIO()
    im.save(stream,'PNG',compress_level=3)
    return stream.getvalue()

def view(s,tab='home',admin=False,demo=False,prefix='g',note=''):
    if demo and not s.get('install'):s=demo_data()
    now=datetime.now(timezone.utc).strftime('%H:%M UTC')
    lines=[]
    buttons=[]
    def b(title,target):return btn(title,prefix+':'+target)
    def addrow(*items):buttons.append(list(items))
    status='В сети' if s.get('ok') else html.escape(s.get('phase','Проверка'))
    url=f"http://{s.get('ip')}:{s.get('port')}/v1"
    ready=s.get('ok') and s.get('ip') and s.get('port')
    progress=s.get('install') if tab in ('home','status','report') else None
    short=[]
    if progress:
        p=progress
        title='Ошибка запуска' if p['failed'] else 'Запуск завершён' if p['completed']==8 else 'Первый запуск' if p['first'] else 'Запуск'
        lines=[f"<b>GLIMMER  /  {title}</b>    {code(duration(p['elapsed']))}"]
        history=[]
        for i in range(p['stage']):
            mark='✓' if i<p['completed'] else '×' if p['failed'] else '›'
            history.append(f'{i+1:02} {mark} {STEPS[i]}')
        if history:lines+=['<pre>'+html.escape('\n'.join(history))+'</pre>']
        lines+=[html.escape(p['detail'])]
        if p.get('amount'):lines.append(code(p['amount']))
        short=[f"<b>GLIMMER</b>  /  {p['completed']} из 8   ·   {now}"]
        if p['failed']:short+=['Установка остановлена. Владелец может повторить запуск.']
        if tab!='report':addrow(b('Обновить','home'))
        if admin and p['failed']:addrow(b('Управление','control'))
    elif tab in ('home','status'):
        lines=[f'<b>GLIMMER  /  {status}</b>    {code(now)}',code(profile(s)),
               f"Активно {s.get('jobs',0)}    Очередь {s.get('queue',0)}"]
        if s.get('total'):lines.append(f"VRAM {s['used']/1024:.1f} / {s['total']/1024:.1f} GiB   ·   GPU {s['busy']}%   ·   {s['temp']} °C")
        if s.get('count'):lines.append(f"Средняя скорость {s['tps']:.1f} ток/с")
        short=[f'<b>GLIMMER</b>  /  {status}   ·   {now}']
        for a in [lines,short]:
            if s.get('count'):a.append('↑ '+num(s['received'])+'   ↓ '+num(s['sent'])+'   ·   '+num(s['count'])+' ответов')
            if ready:a.append(code(url))
            elif s.get('ok'):a.append('Не найден внешний адрес для 10100/tcp.')
            if s.get('report') and s['report']['completed']==8:a.append('Запуск  8/8   ·   '+duration(s['report']['elapsed']))
        addrow(b('↻  Обновить','home'),b('Доступ к API  ›','api'))
        if s.get('report') or demo:addrow(b('Журнал запуска','report'),b('OpenCode','help'))
        elif not admin:addrow(b('Как подключиться','help'))
        if admin:addrow(b('Профили','config'),b('Управление','control'))
    elif tab=='api':
        lines=['<b>GLIMMER  /  API</b>    '+status]
        if ready and s.get('key'):
            lines+=['','Base URL',code(url),'Модель',code(MODEL),'Ключ группы',code(s['key']),'','HTTP без шифрования.']
            addrow(copy('Копировать URL',url),copy('Модель',MODEL))
            addrow(copy('Скопировать ключ',s['key']))
        else:lines+=['Доступ появится после проверки модели и внешнего адреса.']
    elif tab=='help':
        lines=['<b>GLIMMER  /  OpenCode</b>','','01   Выберите OpenAI Compatible.',
               '02   Скопируйте URL, модель и ключ из раздела API.',
               '03   Проверьте limit.context в клиенте.','',
               'Статус отражает локальную проверку API. Внешний порт проверьте из клиента. HTTP не шифрует трафик.']
        addrow(b('Доступ к API  ›','api'))
    elif tab=='config' and admin:
        lines=['<b>GLIMMER  /  Профили</b>',code(profile(s)),'',code('/config 2 524288 32768'),
               'Потоки · контекст · лимит ответа. 0 снимает лимит ответа.']
        short=['<b>Профили</b>   /   Выберите режим или введите /config']
        keys=list(PRESETS)
        for i in range(0,6,2):
            buttons.append([b(f'{k.title()} · {n} × {num(c)}','pick.'+k) for k in keys[i:i+2] for n,c in [PRESETS[k]]])
    elif tab=='control' and admin:
        lines=['<b>GLIMMER  /  Управление</b>',code(profile(s)),'','Остановка модели не прекращает оплату аренды Vast.']
        addrow(b('Запустить','ask.start'),b('Остановить','ask.stop'))
        addrow(b('Перезапуск','ask.restart'),b('Замер скорости','ask.bench'))
        addrow(b('Заменить ключ группы','ask.rotate'))
        addrow(b('Повторить установку','ask.install'))
    else:raise ValueError('Unknown view')
    if tab not in ('home','status'):addrow(b('‹  Обзор','home'))
    def text(block):
        if demo:block=['<b>DEMO  /  Тестовые данные</b>']+block
        if note:block=block+['',html.escape(note[:210])]
        return '\n'.join(block)
    # Only metadata for the visual. The key stays in the separate /api text.
    safe={k:v for k,v in s.items() if k not in ('key','ip','port')}
    return dict(text=text(lines),parse_mode='HTML',reply_markup={'inline_keyboard':buttons},
                link_preview_options={'is_disabled':True},_visual=(safe,tab,demo,text(short or lines)))

def send(api,chat,page,mid=None):
    payload=page.copy()
    spec=payload.pop('_visual',None)
    photo=None
    if spec and isinstance(api,Telegram):
        try:photo=render(*spec[:3])
        except (ImportError,OSError,ValueError,KeyError,TypeError):pass
    def deliver(message_id):
        if photo:
            caption=spec[3]
            kwargs=dict(chat_id=chat,reply_markup=payload['reply_markup'],_png=photo)
            if message_id:
                media=dict(type='photo',media='attach://frame',caption=caption,parse_mode='HTML')
                return api('editMessageMedia',message_id=message_id,media=media,**kwargs)
            return api('sendPhoto',photo='attach://frame',caption=caption,parse_mode='HTML',
                       protect_content=True,disable_notification=True,**kwargs)
        if message_id:
            try:return api('editMessageText',chat_id=chat,message_id=message_id,**payload)
            except BotError as e:
                if 'no text' not in str(e).lower():raise
                return api('editMessageCaption',chat_id=chat,message_id=message_id,caption=payload['text'],
                           parse_mode='HTML',reply_markup=payload['reply_markup'])
        return api('sendMessage',chat_id=chat,protect_content=True,disable_notification=True,**payload)
    for _ in range(3):
        try:return deliver(mid)
        except BotError as e:
            why=str(e).lower()
            if mid and 'not modified' in why:return {'message_id':mid}
            if e.code==400 and mid and 'message to edit not found' in why:
                mid=None
                continue
            if e.code==400 and photo:
                photo=None
                continue
            raise
    raise BotError('send',400,'Cannot render message')
