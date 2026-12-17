# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
"""Overdrive. Original 120 BPM deep house cue. Python 3 + NumPy, no samples."""
import sys
import wave
import numpy as np

rate = 48000
beat = 60 / 120
length = 20 * rate
rng = np.random.default_rng(265)
tau = 2*np.pi
drums, bass, keys, lead, fx = [np.zeros((length, 2)) for _ in range(5)]


def clock(seconds):
    return np.arange(round(seconds * rate)) / rate


def pitch(key):
    return 440 * 2 ** ((key - 69) / 12)


def put(bus, onset, signal, pan=0):
    first = round(rate * onset * beat)
    n = min(len(signal), length - first)
    if n > 0:
        bus[first:first+n] += signal[:n, None] * np.sqrt([1-pan, 1+pan])


def noise(t, low, high):
    freqs = np.fft.rfftfreq(len(t), 1/rate)
    band = 1 / np.sqrt((1 + (low/(1+freqs))**8) * (1 + (freqs/high)**8))
    signal = np.fft.irfft(np.fft.rfft(rng.normal(size=len(t))) * band, n=len(t))
    return signal / np.std(signal)


def gate(t, attack, release):
    return (1-np.exp(-t/attack)) * np.minimum(1, (t[-1]-t)/release)


def kick(onset, gain):
    t = clock(.448)
    # Pitch fall into F with a short, layered attack.
    phi = tau * (43.65*t + 1.26*(1-np.exp(-108*t)) + .92*(1-np.exp(-28*t)))
    body = np.tanh(1.7 * np.sin(phi) * np.exp(-6.8*t)) * gate(t,.0006,.125)
    attack = noise(t, 1750, 9600) * np.exp(-540*t) * .13
    put(drums, onset, gain * (body+attack))


def clap(onset):
    for pan in (-.68, .68):
        t = clock(.245)
        hand = noise(t, 870, 8100)
        env = sum(np.where(t>dt, np.exp(-180*(t-dt)), 0)
                  for dt in [.001, .009, .015, .023])
        put(drums, onset-.032, .086*hand*(env + .55*np.exp(-19*t)), pan)
    t = clock(.236)
    skin = np.sin(tau*(199*t+.82*(1-np.exp(-67*t))))
    put(drums, onset, .19*skin*np.exp(-24*t)+.119*noise(t,800,5400)*np.exp(-22*t))


def hat(onset, volume, decay, pan):
    t = clock(.265)
    metal = sum(np.sin(tau*f*t) for f in (6180, 8237, 10721, 11213)) * .095
    put(drums, onset, volume * (noise(t,6800,15000)+metal) *
        np.exp(-decay*t) * gate(t,.0007,.045), pan)


def chord_hit(at, notes, strength):
    # Muted electric keys with a soft tine attack.
    for i, key in enumerate(notes):
        t = clock(1.03)
        phase = tau*pitch(key)*t
        bell = np.sin(phase+.85*np.sin(phase*2.013)*np.exp(-22*t))
        bell += .25*np.sin(phase*2.002)+.10*np.sin(phase*3.007)
        put(keys,at+i*.007,strength*bell*gate(t,.006,.14)*np.exp(-5*t),.30*i-.45)


def low(at, key, dur, level, glide=0):
    t = clock(dur*beat)
    f = pitch(key)
    phase = tau*f*(t+.0015*(1-np.exp(-66*t)))
    phase += tau*f*.055*(2**(glide/12)-1)*(1-np.exp(-t/.055))
    # Solid mono sub plus a short, rounded filter pluck an octave above.
    color = np.exp(-10*t)
    body = np.sin(phase) + (.36+.35*color)*np.sin(2*phase)
    body += (.11+.29*color)*np.sin(3*phase)+.16*color*np.sin(5*phase)
    body += .08*np.sin(4*phase) + .09*color*np.sin(7*phase)
    put(bass,at,level*.61*np.tanh(1.21*body)*gate(t,.004,.035)*np.exp(-.94*t))


def air(at, key, level):
    # Short reply to the chord, leaving space for the delay return.
    t = clock(.86)
    for detune, pan in [(-.004,-.68),(.003,.68)]:
        phase = tau*pitch(key)*((1+detune)*t-.00165*(1-np.exp(-36*t)))
        voice = np.sin(phase+.55*np.sin(phase*2)*np.exp(-11*t))
        voice += .17*np.sin(phase*2.01) + .07*noise(t,2300,5300)
        put(lead,at,level*voice*gate(t,.018,.19)*np.exp(-4.4*t),pan)


def tap(at, f, level, pan):
    t=clock(.15)
    phase=tau*f*(t+.0012*(1-np.exp(-140*t)))
    s=np.sin(phase)+.42*np.sin(1.72*phase)+.27*noise(t,2100,6300)
    put(drums,at,s*level*np.exp(-42*t)*gate(t,.0006,.03),pan)


# Two-bar bass phrase in F minor. Seventh and ninth voicings move above it.
changes = [(29,[56,60,63,67]), (29,[56,60,63,67]),
           (32,[55,58,60,63]), (32,[55,58,60,63]),
           (34,[53,56,60,61]), (34,[53,56,60,61]),
           (29,[56,60,63,67]), (29,[56,60,63,67]),
           (36,[55,58,62,63]), (29,[56,60,63,67])]
for bar,(root,chord) in enumerate(changes):
    pos=bar*4
    for j in range(4):
        if bar==9 and j>0:
            break
        if not (bar==3 and j==3):
            kick(pos+j,.89)
        if j%2:
            clap(pos+j)
            tap(pos+j+.009,404,.077,-.16)
        hat(pos+j+.5,.081 if bar>=4 else .066,17,.22)
        hat(pos+j+.293,.029,71,-.54)
        hat(pos+j+.791,.035,56,.5)
        if bar>=4:
            hat(pos+j,.026,40,-.18)
    if bar<9:
        tap(pos+.785,282,.096,-.46)
        tap(pos+1.54,485,.048,.6)
        tap(pos+2.282,224,.093,.37)
        tap(pos+3.786,343 if bar%2 else 273,.09,-.29)
        if bar%2:
            tap(pos+3.5,403,.067,.37)
    if bar==3:
        for i in range(4):
            tap(pos+3+.25*i,256-30*i,.126,.5-.28*i)
    line = [(0,0,.68,.94),(.765,0,.57,.97),(1.51,12,.25,.67),
            (1.785,0,.84,1),(2.77,0,.4,.79),(3.48,7,.39,.7)]
    if bar%2:
        line = [(0,0,.47,.86),(.51,0,.6,1),(1.27,7,.24,.68),
                (1.765,0,.58,.96),(2.52,0,.67,1),(3.29,12,.2,.62),(3.55,0,.34,.82)]
    for off,delta,dur,level in line:
        if bar==9 and off>0:
            break
        low(pos+off,root+delta,1.58 if bar==9 else dur,level,-2 if off==1.765 else 0)
    t = clock(2.62)
    for i,key in enumerate(chord):
        for pan in (-.81,.81):
            phase=tau*pitch(key)*(1+pan*.005)*t + rng.uniform(0,tau)
            pad=sum(np.sin(h*phase)/h**1.55 for h in range(1,7))
            put(keys,pos,.016*pad*gate(t,.17,.72),pan)
    chord_hit(pos if bar==9 else pos+.5,chord,.053)
    if bar<9:
        chord_hit(pos+2.77 if bar%2 else pos+2.53,chord,.042)
        if bar%2==0:
            chord_hit(pos+1.28,chord,.026)
    if bar in (0,4,6):
        air(pos+1.77,72,.047)
        air(pos+2.29,68,.034)
    elif bar in (2,8):
        air(pos+.78,67,.046)
    if bar in (4,5,6,7):
        chord_hit(pos+3.51,[key+12 for key in chord[1:]],.018)

for downbeat in (0,16,32,36):
    t=clock(1.54)
    put(fx,downbeat,.052*noise(t,4700,14500)*np.exp(-3.2*t),-.3)
    if downbeat:
        t=clock(beat*2)
        put(fx,downbeat-2,.063*noise(t,1900,11000)*(t/t[-1])**3,.28)

# Alternating dotted-eighth echoes, followed by a generated room response.
for repeat in range(1,6):
    delay=round(.75*repeat*beat*rate)
    send=lead[:-delay]+.14*keys[:-delay]+.033*drums[:-delay]
    fx[delay:]+=send[:,::-1]*(.59**repeat)*([.35,1] if repeat%2 else [1,.35])
dry=lead+.73*keys+.16*drums
size=2**21
for channel in (0,1):
    t=clock(1.89)
    room=noise(t,450,4600)*np.exp(-3.8*t)*np.minimum(1,t/.038)
    room[:900]=0
    impulse=np.fft.rfft(room/np.linalg.norm(room),size)
    fx[:,channel]+=.365*np.fft.irfft(impulse*np.fft.rfft(dry[:,channel],size),size)[:length]

time=clock(20)
pulse=1-np.exp(-((time%beat)/.135)**2)
pulse[time>=36*beat+.25]=1
duck=pulse[:,None]
bass*=.10+.90*duck
keys*=.22+.78*duck
lead*=.66+.34*duck
fx*=.57+.43*duck


def render(name, signal):
    signal=np.tanh(signal*1.14)
    signal*=.88/np.abs(signal).max()
    signal[-rate:] *= np.linspace(1,0,rate)[:,None]
    with wave.open(name+'.wav','wb') as out:
        out.setparams((2,2,rate,0,'NONE',''))
        out.writeframes((signal*32767).astype('<i2').tobytes())


render('Overdrive',drums+bass+keys+lead+fx)
render('Club Dub',drums+bass+keys+fx)
render('Night Bass',bass+.33*keys)
render('Drum Track',drums)

# Additional stem mixes for the full-height playlist in the homepage still.
if '--still' in sys.argv:
    render('Electric Keys', keys+.4*fx)
    render('Low Tide', bass+.2*drums+.7*fx)
    render('Deep Pulse', bass+drums)
    render('After Hours', keys+lead+fx)
    render('Night Drive', drums+bass+.6*lead+.5*fx)
    render('Glass Echo', lead+fx)
    render('Blue Hour', .5*bass+keys+.5*lead+.7*fx)
    render('Room Tone', .3*drums+fx)
    render('Last Train', drums+keys+.7*lead+fx)
