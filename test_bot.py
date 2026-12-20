"""Offline, no Telegram token, no GPU, no Vast calls."""
import json, tempfile, unittest, time
from pathlib import Path
import bot
from telegram_ui import *
ROOM=-123456
ADMIN=123
USER=456

class Stub:
    def __init__(self):
        self.calls=[]
        self.messages=[]
        self.busy=''
        self.generation=1
        self.result=''
        self.state=demo_data()
    def __call__(self,method,**data):
        self.messages.append((method,data))
        for row in data.get('reply_markup',{}).get('inline_keyboard',[]):
            for b in row:
                if 'callback_data' in b:assert len(b['callback_data'].encode())<=64
        return {'message_id':data.get('message_id',len(self.messages)+1)}
    def launch(self,a,c=None):self.calls.append((a,c))
    def snapshot(self,force=False):return self.state.copy()

def update(cmd,uid=ADMIN,chat=ADMIN,mid=55):
    msg=dict(message_id=mid,chat={'id':chat,'type':'group' if chat<0 else 'private'})
    user={'id':uid,'is_bot':False}
    if cmd.startswith('/'):
        msg.update({'from':user,'text':cmd})
        return {'message':msg}
    return {'callback_query':{'id':'1','message':msg,'from':user,'data':cmd}}
class Cases(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        bot.STORE=Path(temp.name)
        self.stub=Stub();self.ctl=bot.Controller(self.stub,ROOM,ADMIN,'glimmer_bot',self.stub)
    def event(self,*args):
        self.ctl.cool.clear()
        self.ctl.event(update(*args))
    def test_access(self):
        for msg in ['/api','/start','/status','/help']:
            for uid,chat in ((USER,USER),(USER,ROOM-1),(ADMIN,ROOM-1),(USER,ADMIN)):
                self.event(msg,uid,chat)
        self.assertFalse(self.stub.messages)
        self.event('/api',USER,ROOM)
        self.assertIn('demo-only',self.stub.messages[-1][1]['text'])
        self.stub.state['ok']=False
        self.event('/api',USER,ROOM)
        self.assertNotIn('demo-only',json.dumps(self.stub.messages[-1]))
    def test_forged(self):
        self.event('/rotate')
        token=next(iter(self.ctl.pending))
        for uid in [ADMIN,USER]:
            for cmd in ['ask.stop','go.'+token,'control','config','pick.duo']:
                self.event(self.ctl.session+':'+cmd,uid,ROOM)
            self.event('/config 2 8192 20',uid,ROOM)
        self.assertFalse(self.stub.calls)
        self.event(self.ctl.session+':go.'+token)
        self.event(self.ctl.session+':go.'+token)
        self.assertEqual(self.stub.calls,[('rotate',None)])
    def test_confirm(self):
        self.event('/config 4 210000 32768')
        self.assertFalse(self.stub.calls)
        self.event(self.ctl.session+':go.'+next(iter(self.ctl.pending)))
        self.assertEqual(self.stub.calls,[('profile',dict(streams=4,context=210000,output=32768))])
        self.event('/config 2 3 ;id')
        self.event('old:go.token')
        self.event('/config 4 8192 8192')
        self.assertFalse(self.ctl.pending)
    def test_board(self):
        self.ctl.card()
        self.ctl.card()
        self.assertEqual(len(self.stub.messages),1)
        self.event(self.ctl.session+':api',USER,ROOM,self.ctl.board)
        self.assertEqual(self.stub.messages[-1][0],'sendMessage')
        self.assertNotIn('demo-only',json.dumps(self.stub.messages[0]))
    def test_menus(self):
        sync_commands(self.stub,ROOM,ADMIN,True)
        setups=[data for method,data in self.stub.messages if method=='setMyCommands']
        self.assertEqual([len(x['commands']) for x in setups],[4,4,9])
        for cmd in ['/start','/demo','/config','/control','/api','/bench','/rotate','/help']:
            self.event(cmd)
        self.assertFalse(self.stub.calls)
    def test_expiry(self):
        self.ctl.pending['xxx']=(time.monotonic()-1,'stop',None)
        self.event(self.ctl.session+':go.xxx')
        self.assertFalse(self.stub.calls)
    def test_command_target(self):
        self.event('/api@other_bot',USER,ROOM)
        self.assertFalse(self.stub.messages)
        self.event('/api@glimmer_bot',USER,ROOM)
        self.assertTrue(self.stub.messages)
    def test_no_webhook_or_token_needed(self):
        self.event('/config 0 0 0')
        self.event(self.ctl.session+':ask.shell')
        self.assertFalse(self.stub.calls)
        self.assertFalse(self.ctl.pending)
if __name__=='__main__':unittest.main()
