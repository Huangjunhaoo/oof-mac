"""Rebuild the short, printable OOF! guide from the Mac artwork and embedded text."""
from reportlab.pdfgen import canvas
from reportlab.pdfbase import pdfmetrics as metrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.lib.colors import HexColor
from pathlib import Path
import re,sys
W,H=520,742
I='#1B1E1C'; P='#F5F3EB'; T='#095B53'; R='#FA4F21'; L='#D0F781'; A='#FF805D'; B='#6DDCBE'
G='#4E5954';M='#DADED4'; D='#39413C'; F='#E4EBE0'
for key,face in [('C','Medium'),('N','Light')]:
    metrics.registerFont(TTFont(key,'/System/Library/Fonts/STHeiti '+face+'.ttc',subfontIndex=1))
metrics.registerFont(TTFont('R','/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf'))
c=canvas.Canvas(sys.argv[1],pagesize=(W,H),pageCompression=1,invariant=1,lang='zh-CN')
c.setTitle('OOF! 快速上手');c.setAuthor('OOF!');c.setSubject('播放 / 换拍 / 交替拍与交错拍 / Quick Cook / 演奏与保存')
def rect(x,y,w,h,col,r=0):
    c.setFillColor(HexColor(col))
    c.roundRect(x,H-y-h,w,h,r,stroke=0,fill=1)
def word(x,y,s,z=14,col=I,f='C',align='left',limit=None):
    w=metrics.stringWidth(s,f,z)
    if align=='right':x-=w
    if align=='center':x-=w/2
    if x<30 or x+w>W-30 or (limit and w>limit): print('check width',round(x),round(w),s)
    face=metrics.getFont(f).face
    assert all(ord(a) in face.charWidths for a in s),s
    c.setFillColor(HexColor(col))
    c.setStrokeColor(HexColor(col))
    c.setLineWidth(z*0.024 if f=='C' and z>15 else 0.01)
    o=c.beginText(x,H-y)
    o.setFont(f,z)
    o.setTextRenderMode(2 if f=='C' and z>15 else 0)
    o.textOut(s)
    o.setTextRenderMode(0)
    c.drawText(o)
def para(x,y,lines,z=14,col=G,leading=22):
    for i,s in enumerate(lines):word(x,y+i*leading,s,z,col,'N')
def circle(x,y,r,col):
    c.setFillColor(HexColor(col));c.circle(x,H-y,r,fill=1,stroke=0)
def logo(x,y,width):
    sw=Path('OOFMark.swift').read_text()
    c.saveState();c.translate(x,H-y);c.scale(width/1454,-width/1454);c.translate(-52,-284)
    a=re.findall(r'private static let (\w+) = outline\((\d+), (\d+), \[(.*?)\]\)',sw,re.S)
    assert len(a)==6
    for name,X,Y,seg in a:
        p=c.beginPath();p.moveTo(int(X),int(Y))
        for coords in re.findall(r'\(([\d, ]+)\)',seg):
            p.curveTo(*[int(t) for t in coords.split(',')])
        p.close()
        c.setFillColor(HexColor(P if name in ('left','right') else R if name in ('beat','bang') else I))
        c.drawPath(p,fill=1,stroke=0)
    for X,Y in [(378,465),(804,488)]:c.circle(X,Y,40,fill=1,stroke=0)
    c.restoreState()
def page(n,tag,title,sub):
    key='p'+str(n)
    c.bookmarkPage(key);c.addOutlineEntry(tag+'    '+title,key)
    rect(0,0,W,H,P);logo(31,25,84)
    word(134,46,'快速上手',14,T)
    word(489,46,tag,13,G,'C','right')
    rect(31,67,458,1,M)
    word(31,113,title,30)
    word(32,141,sub,14,G,'N')
    rect(31,697,458,1,M)
    for j in range(4):
        lab=['开声','拍号','采样','保存'][j]
        x=31+62*j
        if n==j+1:rect(x,707,50,23,T,11)
        word(x+25,723,lab,12,P if n==j+1 else G,'C','center')
        c.linkRect(lab,'p'+str(j+1),(x,H-732,x+50,H-705),relative=0,thickness=0)
    word(489,723,'0%d   /   04'%n,13,T,'R','right')
def head(y,n,title):
    rect(31,y-16,24,22,T,6);word(43,y,n,13,P,'R','center')
    word(65,y+1,title,17)
def note(y,title,lines,h=81):
    rect(31,y,458,h,F,13)
    word(46,y+23,title,14,T)
    para(46,y+45,lines,12.7,I,19)
    assert all(metrics.stringWidth(v,"N",12.7)<430 for v in lines),lines
def row(y,label,body):
    word(31,y,label,15,T)
    word(125,y,body,14,I,'N')
def end():c.showPage()

page(1,'第一次打开','按一下空格，听一圈。','OOF! 是一台双轨鼓机。A、B 各放一段鼓，合起来就是你的节奏。')
rect(31,164,458,139,I,17)
rect(49,181,103,35,L,9)
c.setFillColor(HexColor(I))
q=c.beginPath();q.moveTo(65,H-192);q.lineTo(76,H-198);q.lineTo(65,H-205);q.close()
c.drawPath(q,fill=1,stroke=0)
word(89,204,'播放',16)
word(172,204,'110',23,P,'R');word(221,204,'BPM',12,L,'R')
word(470,203,'工程 3    7+6',15,P,'C','right')
for k,(label,sz,col) in enumerate([('A',7,A),('B',6,B)]):
    y=240+32*k
    word(50,y+5,label,15,col,'R')
    for j in range(sz):
        w=48
        rect(82+j*(w+7),y-8,w,16,col if j==0 else D,4)
        if j:rect(82+j*55,y-8,3,16,col,1.3)
word(31,329,'分享版第一次打开会载入「7+6」。再按一次空格就停。',14,T)
head(373,'1','先把两条鼓拆开听')
para(31,402,['把 B 的音量拉到 0，只听 A。慢慢推回 B，留意两边的重拍。','点波形上方的素材名打开律动库。点波形两侧的箭头就能换鼓。'])
head(464,'2','拧一个旋钮，听一次变化')
row(495,'密度','往左拧，鼓点变少，空位就留出来了。')
row(523,'打乱','让鼓点换位置。先从 20 开始，听哪里变了。')
row(551,'演变','让两轨多打几轮，听它们轮流加花、接句。')
word(31,579,'上下拖动旋钮，按住 Shift 可以细调，双击复位。',13,G,'N')
note(603,'装好后，点顶部的「？」随时重看教程。',['解压后，把 OOF!.app 拖进「应用程序」。已有同名应用可保留两份。','Apple 芯片 Mac，macOS 15 起。未公证，首次打开可能有提示。'])
end()

page(2,'换拍与汇合','多一拍，还是错开一拍？','先用脚打稳拍子，再听鼓。下面的例子都把两条轨的速率设为 x1。')
head(181,'1','换拍   /   改一小节有几拍')
para(31,209,['先关掉 A 的交替拍。点 A 波形下的拍号，从 4/4 换到 3/4。','原来数「一二三四」，现在数「一二三」。只改 A 就断开旁边的链环。'])
head(273,'2','交替拍   /   同一条轨轮流数')
para(31,302,['断开「交替拍」自己的链环，点「设置」，选 A，调成 2 小节。','点两格，依次选 4/4、5/4，点「保存」，再把 A 切到「开」。'])
rect(31,344,458,75,I,13)
for start,num in [(49,4),(258,5)]:
    word(start,367,str(num)+'/4',15,L,'R')
    for j in range(num):
        x=start+j*43
        rect(x,378,35,26,L if j==0 else D,6)
        word(x+17.5,396,str(j+1),14,I if j==0 else P,'R','center')
word(31,446,'数完五拍又回到四拍。关掉交替拍，原先的固定拍号就回来了。',13,T)
head(488,'3','交错拍   /   两条轨同时数，起点慢慢错开')
para(31,516,['打开分享版工程 3「7+6」。A 是 7/8，数七下，B 是 6/8，数六下。','下面每一格是半拍。亮色是每小节的开头，最右侧一起落回第一拍。'],13.6)
rect(31,554,458,82,I,12)
for r,(name,N,co) in enumerate([('A',7,A),('B',6,B)]):
    y=575+r*29
    word(44,y+9,name,14,co,'R')
    for j in range(43):
        rect(65+j*9.48,y-4,6.5,16,L if j==42 else co if j%N==0 else D,2)
word(31,660,'看「汇合」从 1/21 走到 21/21，再回到 1/21。',15,T)
word(31,683,'A 走了 6 小节，B 走了 7 小节。两边都走了 42 个半拍，也就是 21 拍。',13,G,'N')
end()

page(3,'Quick Cook','拍两下手，让鼓替你打。','打开右上角 Quick Cook。口哨、说话、琴弦、钥匙和揉纸声都能用。')
rect(31,164,458,117,I,15)
word(48,193,'小声音',17,L)
word(472,192,'第一层练习',13,P,'C','right')
for i,lab in enumerate(['等 A 的下一小节','拍一下','再拍一下','自动停']):
    x=[49,190,281,397][i]
    if i==0:
        for j in range(4):rect(x+28*j,215,23,8,L if j==3 else D,3)
    elif i<3:
        for j,h in enumerate([4,13,29,23,8,14,9,6,3,4,2]):
            rect(x+7*j,219-h/2,4,h,A if i==1 else B,2)
    else:
        rect(x+15,210,18,18,L,4)
    word(x,258,lab,12.5,P)
head(320,'1','选输入，再点「叠录主打」')
para(31,348,['用工程 3 试录。戴耳机，选麦克风输入。按空格播放，点「叠录主打」。','看拍灯，等 A 下一小节第一拍再拍手。一小节录完，鼓点就会用上它。'],13.6)
head(406,'2','让你的声音冒出来')
para(31,435,['把 A、B 的音量拉低，保留它们的密度。听听拍手怎样跟着鼓点走。','试试「打散」和「重音」。把「分离」拧高一点，听声音左右移动。'],13.6)
word(31,490,'主打',14,T)
word(244,490,'点缀',14,T)
for j in range(8):
    x=82+(j%4)*31+(213 if j>=4 else 0)
    rect(x,474,21,21,T if j==0 else '#D6DCD1',5)
    word(x+10.5,489,str(j%4+1),11,P if j==0 else G,'R','center')
para(31,521,['两组各有 4 层。点已有声音的方块再录会覆盖它，撤销只动选中层。','想换到工程 2「Funk」听八层叠录，先按第 4 页的方法存好新录音。'],13.5)
note(568,'想保留一整段？换到另两个页面。',['「乐句」点「录乐句」，吹一句口哨，按空格结束，听它循环。','「齐奏」点「录齐奏」，敲一段，空格结束。播放时按住 U 到下小节。','跟奏 100% 时，鼓只打识别到的落点。往左拧，鼓会在空位里加花。'],112)
end()

page(4,'演奏与保存','给最后一下加点回声。','播放时，等一句快结束，按住 E，鼓一响就松手。让回声落进空拍。')
rect(31,165,458,131,I,15)
for i,(key,name) in enumerate([('E','回声'),('D','大混响'),('G','过门'),('C','变形'),('Z','共振')]):
    x=49+i*86
    rect(x,181,68,38,L if i==0 else D,9)
    word(x+34,207,key,20,I if i==0 else P,'R','center')
    word(x+34,243,name,14,P,'C','center')
word(260,277,'键帽下有短线，表示「保持」。点一下开，再点一下关。',13,L,'C','center')
head(335,'1','按住数字，临时换音色')
para(31,364,['按住 3，再按 E，就能听到第 3 个回声音色。松开数字，回到原音色。','数字 0 选第 10 个。试试 0 加 C 的搓碟，或右键点效果键挑常用音色。'],13.5)
head(425,'2','想留着下次接着改，就存工程')
para(31,454,['点左上角工程名，选一个空位，写个名字，点「存入」。分享版可从 4 开始。','工程会记住双轨、根音、音阶和 Quick Cook 录音。效果音色全局共用。','自己的鼓文件请留在原处。换工程前先存好刚录的声音。'],13.1)
head(541,'3','想让朋友直接听，就导出 WAV')
para(31,569,['完整播放一轮，点「存上轮」或按 ⌘S，得到包含效果的立体声录音。','长循环会按完整小节分段保存。'],13.6)
note(608,'分享包里的三个工程都能直接试。',['点工程名选编号，再点「载入」。1 听交替拍，2 听叠录，3 听交错拍。','本机缺少 Live、Logic 对应循环时，内置鼓会按原拍号和速度演奏。'],80)
end()
c.save()
