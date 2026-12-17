// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
// Cut separate Windows app and renderer takes. No screen or microphone input.
import { readFileSync, writeFileSync, mkdirSync, copyFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../..', import.meta.url));
const [panels, renders, soundtrack, destination] = process.argv.slice(2).map(p => path.resolve(p));
const read = file => JSON.parse(readFileSync(file, 'utf8'));
const frames = read(path.join(panels, 'frames.json'));
mkdirSync(destination);
process.chdir(destination);
const fps = 25;
const ffmpeg = (...args) => execFileSync('ffmpeg', ['-nostdin','-hide_banner','-loglevel','error',...args], {stdio:'inherit'});
const nearest = (records, time, key) => records.reduce((a,b) =>
  Math.abs(a[key]-time) <= Math.abs(b[key]-time) ? a : b);
const index = n => String(n).padStart(3, '0');
const green = 'a7ef74';
const fonts = process.env.WINDIR.replaceAll('\\','/').replace(':','\\:') + '/Fonts';
const type = (text,x,y,size,color='e7efe4',font='segoeui') =>
  `drawtext=fontfile='${fonts}/${font}.ttf':text='${text}':x=${x}:y=${y}:fontsize=${size}:fontcolor=0x${color}`;
const logo = path.join(root,'assets/branding/crossamp-mark.png');
const loop = file => ['-loop','1','-framerate',String(fps),'-i',file];
const output = (seconds, name) => ['-frames:v',String(fps*seconds),'-an','-c:v','ffv1','-pix_fmt','yuv444p',name+'.mkv'];

// Original radial light and record grooves behind the two unretouched panels.
function background(cx, cy, name) {
  const pixels = Buffer.alloc(1280*720*3);
  for (let y=0;y<720;y++) for (let x=0;x<1280;x++) {
    const radius = Math.hypot(x-cx,y-cy);
    const glow = Math.exp(-((radius/465)**2));
    const line = Math.max(0,Math.cos(radius*.33))**15 * glow;
    const at = (1280*y+x)*3;
    pixels[at] = 12 + 19*glow + 18*line;
    pixels[at+1] = 18 + 71*glow + 31*line;
    pixels[at+2] = 24 + 63*glow + 26*line;
  }
  writeFileSync(name,Buffer.concat([Buffer.from('P6\n1280 720\n255\n'),pixels]));
}
// Reproduce measured positions on a clean backdrop. Only the player changes
// while audio is running. The EQ curve and four-entry playlist stay fixed.
const shots = frames.filter(f => f.status === 'playing');
const timeline = Array.from({length:10*fps}, (_,i) => {
  const shot = nearest(shots,1000*i/fps,'ms');
  if (Math.abs(shot.position-1000*i/fps)>500) throw new Error('Out of sync');
  copyFileSync(path.join(panels,'player-'+shot.ms+'.png'),'deck'+index(i)+'.png');
  return shot;
});
for (const step of [0,1,2,3,4,5,6]) {
  if (!timeline.some(s=>s.step===step)) throw new Error('Incomplete docking take');
}

// Select each coordinate by video frame, independent of FFmpeg's filter
// buffering. Overlay frame numbers start at one. Use the same timebase for
// all three panels so a moving group stays edge-to-edge.
function overlay(panel) {
  function coordinate(axis) {
    let previous = 0;
    const offsets = [];
    for (const [i, shot] of timeline.entries()) {
      const px = Math.round(2*shot.windows[panel][axis]);
      if (px<0 || px>(axis===0?1050:668)) throw new Error('Clipped panel');
      if (px !== previous) offsets.push(`(${px-previous})*gte(n,${i+1})`);
      previous = px;
    }
    return offsets.join('+') || '0';
  }
  return `overlay=x='${coordinate(0)}':y='${coordinate(1)}':format=rgb`;
}
background(659,323,'studio.ppm');
const filters = [
  '[0:v]scale=1600:900,format=rgb24[bg]',
  '[1:v]scale=36:36[logo]',
  `[bg][2:v]${overlay(0)}:shortest=1[one]`,
  `[one][3:v]${overlay(1)}[two]`,
  `[two][4:v]${overlay(2)},scale=1280:720:flags=lanczos[stage]`,
  '[stage][logo]overlay=32:18:format=rgb,' +
    [type('CrossAmp',80,22,27,'e7efe4','segoeuib'),
     type('WINDOWS     /     NIGHT SHIFT','w-tw-36',28,19,'adbdba'),
     type('Attach panels',90,314,54,green,'segoeuib')+":enable='between(t,6.65,8.35)'",
     type('Overdrive     /     120 BPM',36,674,19,'adbdba')].join(',')
];
writeFileSync('panels.txt',filters.join(';'));
ffmpeg(...loop('studio.ppm'),...loop(logo),'-i','deck%03d.png',
  ...loop(path.join(panels,'equalizer.png')), ...loop(path.join(panels,'playlist.png')),
  '-filter_complex_script','panels.txt',...output(10,'windows'));

for (const [preset, number] of [['Halo Drift','02'],['Silkwave','03']]) {
  const dir = path.join(renders,preset);
  const clip = read(path.join(dir,'capture.json'));
  if (clip.code || clip.final.error || !clip.final.pcmFrames) throw new Error('Invalid capture');
  for (let i=0;i<4*fps;i++) {
    const shot = nearest(clip.frames,.2+i/fps,'elapsed');
    if (!shot.rms || Math.abs(shot.elapsed-(.2+i/fps)) > .2) throw new Error('No active PCM frame');
    copyFileSync(path.join(dir,shot.file),number+index(i)+'.bmp');
  }
  ffmpeg('-i',number+'%03d.bmp','-vf',
    [type(number+'    /    .MILK',58,584,19,green),type(preset,55,621,40,'eef6f0','segoeuib')].join(','),
    ...output(4,number));
}

background(640,342,'outro.ppm');
ffmpeg(...loop('outro.ppm'),...loop(logo),'-filter_complex',
  '[1:v]scale=112:112[logo];[0:v][logo]overlay=584:160:format=rgb,'+
  [type('CrossAmp','(w-tw)/2',316,84,'e7efe4','segoeuib'),
   type('crossamp.vargajoe.eu       /       crossamp.vargajoe.hu','(w-tw)/2',457,30,green),
   'fade=in:d=0.16','fade=out:st=1.72:d=0.28'].join(','),...output(2,'outro'));
writeFileSync('cut.txt',['windows','02','03','outro'].map(name=>'file '+name+'.mkv\n').join(''));
ffmpeg('-f','concat','-safe','1','-i','cut.txt','-i',soundtrack,
  '-map_metadata','-1','-pix_fmt','yuv420p','-c:v','libx264','-preset','medium','-crf','17',
  '-af','volume=-5dB','-c:a','aac','-b:a','192k','-movflags','+faststart','crossamp.mp4');
