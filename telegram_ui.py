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
PUBLIC = [('start','🌸 Открыть панель'),('status','💚 Состояние сервера'),
          ('api','🔌 Подключение к API'),('help','📖 Как подключиться')]
ADMIN = PUBLIC + [('config','🎛 Потоки, контекст и ответ'),('control','⚙️ Управление моделью'),
                  ('bench','⏱ Тест скорости'),('rotate','🔑 Заменить ключ группы'),
                  ('demo','🎨 Пример интерфейса')]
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
        req=urllib.request.Request(url,json.dumps(data).encode(),{'Content-Type':'application/json'})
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
def view(s,tab='home',admin=False,demo=False,prefix='g',note=''):
    if demo:s=demo_data()
    now=datetime.now(timezone.utc).strftime('%H:%M UTC')
    head='🌸 <b>Glimmer</b>   ⋆   <b>Siphon</b>   <code>NVFP4</code>'
    if demo:head='🎨 <b>ДЕМО  ·  данные вымышлены</b>\n'+head
    lines=[head]
    buttons=[]
    def b(title,target):return btn(title,prefix+':'+target)
    status='🟢 <b>Модель отвечает</b>' if s.get('ok') else '🟡 <b>'+html.escape(s.get('phase','Проверяю API'))+'</b>'
    creds=bool(s.get('ok') and s.get('key') and s.get('ip') and s.get('port'))
    url=f"http://{s.get('ip')}:{s.get('port')}/v1"
    if tab in ('home','status'):
        lines += ['',status+'   ·   '+now, '✧  '+html.escape(s.get('gpu','RTX 5090'))+'   ·   DFlash-2   ·   '+code('B'+str(s['streams'])),
                  'Контекст  '+code(num(s['context']))+'     В работе  '+code(str(s.get('jobs',0)))+'     Очередь  '+code(s.get('queue',0))]
        if s.get('total'):
            ratio=min(10,round(10*s['used']/s['total']))
            lines += ['',code('▰'*ratio+'▱'*(10-ratio))+f"   {s['used']/1024:.1f} / {s['total']/1024:.1f} GiB",
                      f"GPU  {s['busy']}%    ·    {s['temp']} °C"]
        if s.get('count'):
            lines += [f"Средняя скорость   <b>{s['tps']:.1f} ток/с</b>",
                      '↑ '+num(s['received'])+'   ↓ '+num(s['sent'])+'    ·    '+num(s['count'])+' ответов']
        if s.get('ip') and s.get('port'):lines+=['',code(url)]
        if not s.get('ok') and s.get('progress'):lines+=['',html.escape(s['progress'])]
        buttons=[[b('↻  Обновить','home'),b('🔌  Доступ к API','api')]]
        if admin:buttons+=[[b('🎛  Профиль','config'),b('⚙  Управление','control')]]
        else:buttons+=[[b('Как подключиться','help')]]
    elif tab=='api':
        lines+=['',status]
        if creds:
            lines+=['','<b>OpenAI Compatible</b>',code(url),
                    'Модель   '+code(MODEL),'','🔑 <b>Ключ группы</b>',code(s['key']),
                    '','⚠️ HTTP без шифрования. Не передавайте секреты.']
            buttons=[[copy('📋 URL',url),copy('📋 Модель',MODEL)],[copy('🔑 Скопировать ключ',s['key'])]]
        elif s.get('ok'):
            lines+=['Не найден публичный IP или порт. Проверьте проброс 10100/tcp в Vast.']
        else:lines+=['Данные для подключения появятся после запуска.']
    elif tab=='help':
        lines+=['','<b>Подключение к OpenCode</b>','1. Выберите OpenAI Compatible.',
                '2. Скопируйте URL, модель и ключ из раздела API.',
                '3. Установите лимит контекста не выше заявленного моделью.',
                '','SSH, сертификат и туннель не нужны. HTTP не шифрует запросы.',
                '','<b>Статус</b> проверяет API внутри инстанса. Внешняя сеть проверяется клиентом.']
        buttons=[[b('🔌 Подключение','api')]]
    elif tab=='config' and admin:
        lines+=['','🎛 <b>Настройки генерации</b>',code(profile(s)),
                '','Выберите профиль. Перед перезапуском будет подтверждение.',
                '','Для своих значений отправьте','<code>/config 2 524288 32768</code>',
                'Потоки · контекст · лимит ответа (0 — авто).']
        keys=list(PRESETS)
        for i in range(0,6,2):
            buttons.append([b(f'{k.title()} · {n} × {num(c)}','pick.'+k) for k in keys[i:i+2] for n,c in [PRESETS[k]]])
    elif tab=='control' and admin:
        lines+=['',status,code(profile(s)),'','Управление моделью. Аренда Vast продолжает тарифицироваться, даже если остановить модель.']
        buttons=[[b('▶ Запуск','ask.start'),b('Ⅱ Стоп','ask.stop')],[b('↻ Перезапуск','ask.restart'),b('⏱ Тест','ask.bench')],
                 [b('🔑 Новый ключ группы','ask.rotate')],[b('🛠 Повтор установки','ask.install')]]
    else:raise ValueError('Unknown view')
    if tab not in ('home','status'):buttons.append([b('‹  Обзор','home')])
    if note:lines+=['',html.escape(note[:210])]
    if demo:lines+=['','<i>Это макет. Адрес и ключ не работают.</i>']
    return dict(text='\n'.join(lines),parse_mode='HTML',reply_markup={'inline_keyboard':buttons},
                link_preview_options={'is_disabled':True})
def send(api,chat,page,mid=None):
    if mid:
        try:return api('editMessageText',chat_id=chat,message_id=mid,**page)
        except BotError as e:
            if 'not modified' in str(e):return {'message_id':mid}
            if e.code!=400:raise
    return api('sendMessage',chat_id=chat,protect_content=True,disable_notification=True,**page)
