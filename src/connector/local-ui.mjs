export function localPage(nonce) {
  return String.raw`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Wonderkid Connector</title>
<style>
@font-face{font-family:"Barlow Condensed";font-style:italic;font-weight:800;font-display:swap;src:url("/assets/fonts/barlow-condensed-extrabold-italic-latin.woff2") format("woff2")}
:root{color-scheme:light;--paper:#f4f5f3;--steel:#e1e5e1;--ink:#202427;--muted:#535c5d;--line:#bcc4c1;--red:#b71929;--dark-red:#da3341;--graphite:#15181b;--slate:#31373a;--display:"Barlow Condensed","Arial Narrow","Segoe UI",sans-serif}
*{box-sizing:border-box}
body{font:16px/1.5 "Segoe UI",Arial,sans-serif;background:var(--steel) radial-gradient(circle,#b9c2bd 1.2px,transparent 1.6px) 0 0/14px 14px;color:var(--ink);margin:0}
main{max-width:960px;margin:0 auto;padding:0 40px 40px;background:var(--paper);min-height:100vh}
.connector-shell{display:flex;align-items:center;justify-content:space-between;gap:18px;margin:0 -40px 28px;padding:24px 40px;background:var(--graphite);color:var(--paper)}
.brand{display:block;order:2;width:min(168px,36%);height:auto}
h1{font:italic 800 clamp(36px,6vw,58px)/1.08 var(--display);margin:0}
p{max-width:70ch}
label{display:block;font-weight:600;margin:14px 0 6px}
input,select{width:100%;min-height:44px;padding:10px 12px;border:1px solid #82909d;background:#fff;color:var(--ink);border-radius:2px;font:inherit}
input[type=checkbox]{width:20px;height:20px;min-height:0;margin:0 8px 0 0;vertical-align:middle;accent-color:var(--red)}
button,a.button{display:inline-block;min-height:44px;cursor:pointer;border:1px solid var(--red);background:var(--red);color:#fff;padding:10px 16px;margin:10px 8px 0 0;font:600 15px/1.4 "Segoe UI",Arial,sans-serif;text-decoration:none;border-radius:2px;transition:background .15s,border-color .15s}
button:hover,a.button:hover{background:#a4111c;border-color:#a4111c}
button.secondary{background:var(--paper);border-color:#82909d;color:var(--ink)}
button.secondary:hover{background:var(--steel);border-color:var(--ink)}
:where(button,a,input,select,summary):focus-visible{outline:3px solid var(--red);outline-offset:3px}
button:disabled{opacity:.5;cursor:not-allowed}
[hidden]{display:none!important}
.status-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));margin:0;border-block:1px solid var(--line);background:#fff}
.status-grid>div{min-width:0;padding:14px 16px}
.status-grid>div+div{border-inline-start:1px solid var(--line)}
.status-grid dt{font-size:13px;font-weight:600;color:var(--muted)}
.status-grid dd{margin:3px 0 0;overflow-wrap:anywhere}
.status-grid strong{display:block;font-size:17px}
.status-grid strong[data-tone="ok"]{color:#216b47}
.status-grid strong[data-tone="attention"]{color:#825512}
.status-grid span{display:block;font-size:14px;color:var(--muted)}
.status-grid span:empty{display:none}
#recovery{padding:14px 0 16px}
#next-step{margin:0}
#recovery-feedback{margin:12px 0 0;color:#216b47;font-weight:600}
#recovery-feedback[data-tone="attention"]{color:#825512}
#recovery-feedback:empty,#error:empty{display:none}
#error{color:#8c1520;background:#fce9eb;border-inline-start:3px solid var(--red);margin:0 0 16px;padding:11px 14px;white-space:pre-line}
.settings{border-top:1px solid var(--line)}
.settings:last-child{border-bottom:1px solid var(--line)}
summary{cursor:pointer;font:italic 800 clamp(23px,3vw,28px)/1.2 var(--display);padding:16px 4px}
summary::marker{font:14px "Segoe UI",sans-serif;color:var(--muted)}
.settings[open]>summary::marker{color:var(--red)}
.settings[open]{padding-bottom:16px}
.settings p{font-size:14px;color:var(--muted);margin:4px 0 8px}
@media(max-width:600px){main{padding:0 20px 22px}.connector-shell{margin:0 -20px 20px;padding:19px 20px}.status-grid{grid-template-columns:1fr}.status-grid>div{padding:10px 12px}.status-grid>div+div{border-inline-start:0;border-top:1px solid var(--line)}button,a.button{max-width:100%;margin-right:6px}}
@media(prefers-reduced-motion:reduce){button,a.button{transition:none}}
</style>
<main><header class="connector-shell"><svg class="brand" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1056.7188 114.765625" role="img" aria-label="Wonderkid Life"><title>Wonderkid Life</title><defs><clipPath id="life"><rect x="800" y="0" width="256.7188000000001" height="114.765625"/></clipPath></defs><path d="M36.6406,75.7813 L58.3594,0 L75.5469,0 L97.2656,75.7813 L111.875,0 L133.9063,0 L107.7344,113.5938 L87.5781,113.5938 L67.4219,34.2188 L46.3281,113.5938 L26.1719,113.5938 L0,0 L22.0313,0 Z M171.25,114.7656 C160.1563,114.7656 151.5495,111.6797 145.4297,105.5078 C139.3099,99.3359 136.25,90.651 136.25,79.4531 L136.25,66.25 C136.25,55.1563 139.3099,46.5625 145.4297,40.4688 C151.5495,34.375 160.1563,31.3281 171.25,31.3281 C182.3437,31.3281 190.9505,34.375 197.0703,40.4688 C203.1901,46.5625 206.25,55.1563 206.25,66.25 L206.25,79.6875 C206.25,90.8333 203.1901,99.4661 197.0703,105.5859 C190.9505,111.7057 182.3437,114.7656 171.25,114.7656 Z M171.25,94.1406 C175.5208,94.1406 178.8542,92.8776 181.25,90.3516 C183.6458,87.8255 184.8438,84.2708 184.8438,79.6875 L184.8438,66.25 C184.8438,61.7188 183.6458,58.2031 181.25,55.7031 C178.8542,53.2031 175.5208,51.9531 171.25,51.9531 C166.9271,51.9531 163.5807,53.2031 161.2109,55.7031 C158.8411,58.2031 157.6563,61.7188 157.6563,66.25 L157.6563,79.6875 C157.6563,84.2708 158.8411,87.8255 161.2109,90.3516 C163.5807,92.8776 166.9271,94.1406 171.25,94.1406 Z M225.7813,113.5938 L225.7813,32.5 L247.1875,32.5 L247.1875,113.5938 Z M272.6563,113.5938 L272.6563,64.4531 C272.6563,60.4427 271.5364,57.3568 269.2969,55.1953 C267.0573,53.0339 263.8281,51.9531 259.6094,51.9531 C255.5989,51.9531 252.526,53.0599 250.3906,55.2734 C248.2552,57.487 247.1875,60.599 247.1875,64.6094 L245.5469,46.6406 C247.8906,41.7448 250.7422,37.9688 254.1016,35.3125 C257.4609,32.6563 261.8229,31.3281 267.1875,31.3281 C275.7292,31.3281 282.3437,34.2057 287.0313,39.9609 C291.7187,45.7161 294.0625,53.8542 294.0625,64.375 L294.0625,113.5938 Z M358.9063,113.5938 L358.9063,0 L380.3125,0 L380.3125,113.5938 Z M340.0781,114.7656 C331.4323,114.7656 324.7266,111.7057 319.9609,105.5859 C315.1953,99.4661 312.8125,90.8333 312.8125,79.6875 L312.8125,66.7188 C312.8125,55.4167 315.1953,46.6927 319.9609,40.5469 C324.7266,34.401 331.4323,31.3281 340.0781,31.3281 C344.401,31.3281 348.3463,32.6172 351.9141,35.1953 C355.4818,37.7734 358.3594,41.4323 360.5469,46.1719 L358.9063,64.1406 C358.9063,61.3802 358.4375,59.0234 357.5,57.0703 C356.5625,55.1172 355.2083,53.6458 353.4375,52.6563 C351.6667,51.6667 349.4792,51.1719 346.875,51.1719 C342.8125,51.1719 339.6875,52.5391 337.5,55.2734 C335.3125,58.0078 334.2188,61.849 334.2188,66.7969 L334.2188,79.6875 C334.2188,84.5833 335.3125,88.3464 337.5,90.9766 C339.6875,93.6068 342.8125,94.9219 346.875,94.9219 C349.4792,94.9219 351.6667,94.4271 353.4375,93.4375 C355.2083,92.4479 356.5625,91.0156 357.5,89.1406 C358.4375,87.2656 358.9063,85 358.9063,82.3438 L360,100.8594 C358.3854,105.2865 355.8463,108.7109 352.3828,111.1328 C348.9193,113.5547 344.8177,114.7656 340.0781,114.7656 Z M436.1719,114.7656 C424.401,114.7656 415.2734,111.6016 408.7891,105.2734 C402.3047,98.9453 399.0625,90 399.0625,78.4375 L399.0625,69.2969 C399.0625,57.2135 402.1745,47.8646 408.3984,41.25 C414.6224,34.6354 423.4114,31.3281 434.7656,31.3281 C445.4948,31.3281 453.7891,35.2734 459.6484,43.1641 C465.5078,51.0547 468.4375,62.1615 468.4375,76.4844 L468.4375,81.7969 L412.9688,81.7969 L412.9688,67.3438 L448.9063,67.3438 L448.6719,65.4688 C448.0989,60.8333 446.6406,57.2266 444.2969,54.6484 C441.9531,52.0703 438.776,50.7813 434.7656,50.7813 C429.6093,50.7813 425.612,52.3177 422.7734,55.3906 C419.9349,58.4635 418.5156,62.8125 418.5156,68.4375 L418.5156,78.75 C418.5156,84.2708 420.0651,88.5417 423.1641,91.5625 C426.263,94.5833 430.5989,96.0938 436.1719,96.0938 C439.0364,96.0938 441.875,95.5859 444.6875,94.5703 C447.5,93.5547 450.0521,92.1094 452.3438,90.2344 L452.3438,90.2344 L466.3281,102.6563 L466.3281,102.6563 C462.1094,106.5104 457.3698,109.4922 452.1094,111.6016 C446.8489,113.7109 441.5364,114.7656 436.1719,114.7656 Z M487.1875,113.5938 L487.1875,32.5 L510.1563,32.5 L510.1563,113.5938 Z M532.8125,55.0781 C531.7708,54.0365 530.4948,53.2552 528.9844,52.7344 C527.4739,52.2135 525.7291,51.9531 523.75,51.9531 C519.4271,51.9531 516.0807,53.3464 513.7109,56.1328 C511.3411,58.9193 510.1563,62.7865 510.1563,67.7344 L508.5156,46.6406 C510.7552,41.849 513.6458,38.099 517.1875,35.3906 C520.7291,32.6823 524.6614,31.3281 528.9844,31.3281 C532.3177,31.3281 535.3516,31.862 538.0859,32.9297 C540.8203,33.9974 543.2291,35.5729 545.3125,37.6563 Z M568.3594,107.9688 L565.4688,84.375 L603.2813,32.5 L625.9375,32.5 Z M555.4688,113.5938 L555.4688,0 L576.875,0 L576.875,113.5938 Z M605.1563,113.5938 L584.6875,71.7188 L602.3438,61.0938 L629.9219,113.5938 Z M638.9063,21.4063 L638.9063,0 L660.3125,0 L660.3125,21.4063 Z M638.9063,113.5938 L638.9063,32.5 L660.3125,32.5 L660.3125,113.5938 Z M723.9844,113.5938 L723.9844,0 L745.3906,0 L745.3906,113.5938 Z M705.1563,114.7656 C696.5104,114.7656 689.8047,111.7057 685.0391,105.5859 C680.2734,99.4661 677.8906,90.8333 677.8906,79.6875 L677.8906,66.7188 C677.8906,55.4167 680.2734,46.6927 685.0391,40.5469 C689.8047,34.401 696.5104,31.3281 705.1563,31.3281 C709.4791,31.3281 713.4244,32.6172 716.9922,35.1953 C720.5599,37.7734 723.4375,41.4323 725.625,46.1719 L723.9844,64.1406 C723.9844,61.3802 723.5156,59.0234 722.5781,57.0703 C721.6406,55.1172 720.2864,53.6458 718.5156,52.6563 C716.7448,51.6667 714.5573,51.1719 711.9531,51.1719 C707.8906,51.1719 704.7656,52.5391 702.5781,55.2734 C700.3906,58.0078 699.2969,61.849 699.2969,66.7969 L699.2969,79.6875 C699.2969,84.5833 700.3906,88.3464 702.5781,90.9766 C704.7656,93.6068 707.8906,94.9219 711.9531,94.9219 C714.5573,94.9219 716.7448,94.4271 718.5156,93.4375 C720.2864,92.4479 721.6406,91.0156 722.5781,89.1406 C723.5156,87.2656 723.9844,85 723.9844,82.3438 L725.0781,100.8594 C723.4635,105.2865 720.9244,108.7109 717.4609,111.1328 C713.9974,113.5547 709.8958,114.7656 705.1563,114.7656 Z M811.0156,113.5938 L811.0156,0 L832.4219,0 L832.4219,113.5938 Z M820.5469,113.5938 L820.5469,92.9688 L887.1094,92.9688 L887.1094,113.5938 Z M900,21.4063 L900,0 L921.4063,0 L921.4063,21.4063 Z M900,113.5938 L900,32.5 L921.4063,32.5 L921.4063,113.5938 Z M943.6719,113.5938 L943.6719,21.4844 C943.6719,14.349 945.3125,8.9844 948.5938,5.3906 C951.875,1.7969 956.9791,0 963.9063,0 L978.75,0 L978.75,19.0625 L969.6875,19.0625 C968.0729,19.0625 966.901,19.6745 966.1719,20.8984 C965.4427,22.1224 965.0781,23.5677 965.0781,25.2344 L965.0781,113.5938 Z M935.0781,50.7813 L935.0781,32.5 L978.75,32.5 L978.75,50.7813 Z M1024.4531,114.7656 C1012.6823,114.7656 1003.5547,111.6016 997.0703,105.2734 C990.5859,98.9453 987.3438,90 987.3438,78.4375 L987.3438,69.2969 C987.3438,57.2135 990.4557,47.8646 996.6797,41.25 C1002.9036,34.6354 1011.6927,31.3281 1023.0469,31.3281 C1033.776,31.3281 1042.0703,35.2734 1047.9297,43.1641 C1053.7891,51.0547 1056.7188,62.1615 1056.7188,76.4844 L1056.7188,81.7969 L1001.25,81.7969 L1001.25,67.3438 L1037.1875,67.3438 L1036.9531,65.4688 C1036.3801,60.8333 1034.9219,57.2266 1032.5781,54.6484 C1030.2344,52.0703 1027.0573,50.7813 1023.0469,50.7813 C1017.8906,50.7813 1013.8932,52.3177 1011.0547,55.3906 C1008.2161,58.4635 1006.7969,62.8125 1006.7969,68.4375 L1006.7969,78.75 C1006.7969,84.2708 1008.3463,88.5417 1011.4453,91.5625 C1014.5443,94.5833 1018.8802,96.0938 1024.4531,96.0938 C1027.3176,96.0938 1030.1563,95.5859 1032.9688,94.5703 C1035.7813,93.5547 1038.3333,92.1094 1040.625,90.2344 L1040.625,90.2344 L1054.6094,102.6563 L1054.6094,102.6563 C1050.3906,106.5104 1045.651,109.4922 1040.3906,111.6016 C1035.1301,113.7109 1029.8176,114.7656 1024.4531,114.7656 Z" fill="#ffffff"/><path d="M36.6406,75.7813 L58.3594,0 L75.5469,0 L97.2656,75.7813 L111.875,0 L133.9063,0 L107.7344,113.5938 L87.5781,113.5938 L67.4219,34.2188 L46.3281,113.5938 L26.1719,113.5938 L0,0 L22.0313,0 Z M171.25,114.7656 C160.1563,114.7656 151.5495,111.6797 145.4297,105.5078 C139.3099,99.3359 136.25,90.651 136.25,79.4531 L136.25,66.25 C136.25,55.1563 139.3099,46.5625 145.4297,40.4688 C151.5495,34.375 160.1563,31.3281 171.25,31.3281 C182.3437,31.3281 190.9505,34.375 197.0703,40.4688 C203.1901,46.5625 206.25,55.1563 206.25,66.25 L206.25,79.6875 C206.25,90.8333 203.1901,99.4661 197.0703,105.5859 C190.9505,111.7057 182.3437,114.7656 171.25,114.7656 Z M171.25,94.1406 C175.5208,94.1406 178.8542,92.8776 181.25,90.3516 C183.6458,87.8255 184.8438,84.2708 184.8438,79.6875 L184.8438,66.25 C184.8438,61.7188 183.6458,58.2031 181.25,55.7031 C178.8542,53.2031 175.5208,51.9531 171.25,51.9531 C166.9271,51.9531 163.5807,53.2031 161.2109,55.7031 C158.8411,58.2031 157.6563,61.7188 157.6563,66.25 L157.6563,79.6875 C157.6563,84.2708 158.8411,87.8255 161.2109,90.3516 C163.5807,92.8776 166.9271,94.1406 171.25,94.1406 Z M225.7813,113.5938 L225.7813,32.5 L247.1875,32.5 L247.1875,113.5938 Z M272.6563,113.5938 L272.6563,64.4531 C272.6563,60.4427 271.5364,57.3568 269.2969,55.1953 C267.0573,53.0339 263.8281,51.9531 259.6094,51.9531 C255.5989,51.9531 252.526,53.0599 250.3906,55.2734 C248.2552,57.487 247.1875,60.599 247.1875,64.6094 L245.5469,46.6406 C247.8906,41.7448 250.7422,37.9688 254.1016,35.3125 C257.4609,32.6563 261.8229,31.3281 267.1875,31.3281 C275.7292,31.3281 282.3437,34.2057 287.0313,39.9609 C291.7187,45.7161 294.0625,53.8542 294.0625,64.375 L294.0625,113.5938 Z M358.9063,113.5938 L358.9063,0 L380.3125,0 L380.3125,113.5938 Z M340.0781,114.7656 C331.4323,114.7656 324.7266,111.7057 319.9609,105.5859 C315.1953,99.4661 312.8125,90.8333 312.8125,79.6875 L312.8125,66.7188 C312.8125,55.4167 315.1953,46.6927 319.9609,40.5469 C324.7266,34.401 331.4323,31.3281 340.0781,31.3281 C344.401,31.3281 348.3463,32.6172 351.9141,35.1953 C355.4818,37.7734 358.3594,41.4323 360.5469,46.1719 L358.9063,64.1406 C358.9063,61.3802 358.4375,59.0234 357.5,57.0703 C356.5625,55.1172 355.2083,53.6458 353.4375,52.6563 C351.6667,51.6667 349.4792,51.1719 346.875,51.1719 C342.8125,51.1719 339.6875,52.5391 337.5,55.2734 C335.3125,58.0078 334.2188,61.849 334.2188,66.7969 L334.2188,79.6875 C334.2188,84.5833 335.3125,88.3464 337.5,90.9766 C339.6875,93.6068 342.8125,94.9219 346.875,94.9219 C349.4792,94.9219 351.6667,94.4271 353.4375,93.4375 C355.2083,92.4479 356.5625,91.0156 357.5,89.1406 C358.4375,87.2656 358.9063,85 358.9063,82.3438 L360,100.8594 C358.3854,105.2865 355.8463,108.7109 352.3828,111.1328 C348.9193,113.5547 344.8177,114.7656 340.0781,114.7656 Z M436.1719,114.7656 C424.401,114.7656 415.2734,111.6016 408.7891,105.2734 C402.3047,98.9453 399.0625,90 399.0625,78.4375 L399.0625,69.2969 C399.0625,57.2135 402.1745,47.8646 408.3984,41.25 C414.6224,34.6354 423.4114,31.3281 434.7656,31.3281 C445.4948,31.3281 453.7891,35.2734 459.6484,43.1641 C465.5078,51.0547 468.4375,62.1615 468.4375,76.4844 L468.4375,81.7969 L412.9688,81.7969 L412.9688,67.3438 L448.9063,67.3438 L448.6719,65.4688 C448.0989,60.8333 446.6406,57.2266 444.2969,54.6484 C441.9531,52.0703 438.776,50.7813 434.7656,50.7813 C429.6093,50.7813 425.612,52.3177 422.7734,55.3906 C419.9349,58.4635 418.5156,62.8125 418.5156,68.4375 L418.5156,78.75 C418.5156,84.2708 420.0651,88.5417 423.1641,91.5625 C426.263,94.5833 430.5989,96.0938 436.1719,96.0938 C439.0364,96.0938 441.875,95.5859 444.6875,94.5703 C447.5,93.5547 450.0521,92.1094 452.3438,90.2344 L452.3438,90.2344 L466.3281,102.6563 L466.3281,102.6563 C462.1094,106.5104 457.3698,109.4922 452.1094,111.6016 C446.8489,113.7109 441.5364,114.7656 436.1719,114.7656 Z M487.1875,113.5938 L487.1875,32.5 L510.1563,32.5 L510.1563,113.5938 Z M532.8125,55.0781 C531.7708,54.0365 530.4948,53.2552 528.9844,52.7344 C527.4739,52.2135 525.7291,51.9531 523.75,51.9531 C519.4271,51.9531 516.0807,53.3464 513.7109,56.1328 C511.3411,58.9193 510.1563,62.7865 510.1563,67.7344 L508.5156,46.6406 C510.7552,41.849 513.6458,38.099 517.1875,35.3906 C520.7291,32.6823 524.6614,31.3281 528.9844,31.3281 C532.3177,31.3281 535.3516,31.862 538.0859,32.9297 C540.8203,33.9974 543.2291,35.5729 545.3125,37.6563 Z M568.3594,107.9688 L565.4688,84.375 L603.2813,32.5 L625.9375,32.5 Z M555.4688,113.5938 L555.4688,0 L576.875,0 L576.875,113.5938 Z M605.1563,113.5938 L584.6875,71.7188 L602.3438,61.0938 L629.9219,113.5938 Z M638.9063,21.4063 L638.9063,0 L660.3125,0 L660.3125,21.4063 Z M638.9063,113.5938 L638.9063,32.5 L660.3125,32.5 L660.3125,113.5938 Z M723.9844,113.5938 L723.9844,0 L745.3906,0 L745.3906,113.5938 Z M705.1563,114.7656 C696.5104,114.7656 689.8047,111.7057 685.0391,105.5859 C680.2734,99.4661 677.8906,90.8333 677.8906,79.6875 L677.8906,66.7188 C677.8906,55.4167 680.2734,46.6927 685.0391,40.5469 C689.8047,34.401 696.5104,31.3281 705.1563,31.3281 C709.4791,31.3281 713.4244,32.6172 716.9922,35.1953 C720.5599,37.7734 723.4375,41.4323 725.625,46.1719 L723.9844,64.1406 C723.9844,61.3802 723.5156,59.0234 722.5781,57.0703 C721.6406,55.1172 720.2864,53.6458 718.5156,52.6563 C716.7448,51.6667 714.5573,51.1719 711.9531,51.1719 C707.8906,51.1719 704.7656,52.5391 702.5781,55.2734 C700.3906,58.0078 699.2969,61.849 699.2969,66.7969 L699.2969,79.6875 C699.2969,84.5833 700.3906,88.3464 702.5781,90.9766 C704.7656,93.6068 707.8906,94.9219 711.9531,94.9219 C714.5573,94.9219 716.7448,94.4271 718.5156,93.4375 C720.2864,92.4479 721.6406,91.0156 722.5781,89.1406 C723.5156,87.2656 723.9844,85 723.9844,82.3438 L725.0781,100.8594 C723.4635,105.2865 720.9244,108.7109 717.4609,111.1328 C713.9974,113.5547 709.8958,114.7656 705.1563,114.7656 Z M811.0156,113.5938 L811.0156,0 L832.4219,0 L832.4219,113.5938 Z M820.5469,113.5938 L820.5469,92.9688 L887.1094,92.9688 L887.1094,113.5938 Z M900,21.4063 L900,0 L921.4063,0 L921.4063,21.4063 Z M900,113.5938 L900,32.5 L921.4063,32.5 L921.4063,113.5938 Z M943.6719,113.5938 L943.6719,21.4844 C943.6719,14.349 945.3125,8.9844 948.5938,5.3906 C951.875,1.7969 956.9791,0 963.9063,0 L978.75,0 L978.75,19.0625 L969.6875,19.0625 C968.0729,19.0625 966.901,19.6745 966.1719,20.8984 C965.4427,22.1224 965.0781,23.5677 965.0781,25.2344 L965.0781,113.5938 Z M935.0781,50.7813 L935.0781,32.5 L978.75,32.5 L978.75,50.7813 Z M1024.4531,114.7656 C1012.6823,114.7656 1003.5547,111.6016 997.0703,105.2734 C990.5859,98.9453 987.3438,90 987.3438,78.4375 L987.3438,69.2969 C987.3438,57.2135 990.4557,47.8646 996.6797,41.25 C1002.9036,34.6354 1011.6927,31.3281 1023.0469,31.3281 C1033.776,31.3281 1042.0703,35.2734 1047.9297,43.1641 C1053.7891,51.0547 1056.7188,62.1615 1056.7188,76.4844 L1056.7188,81.7969 L1001.25,81.7969 L1001.25,67.3438 L1037.1875,67.3438 L1036.9531,65.4688 C1036.3801,60.8333 1034.9219,57.2266 1032.5781,54.6484 C1030.2344,52.0703 1027.0573,50.7813 1023.0469,50.7813 C1017.8906,50.7813 1013.8932,52.3177 1011.0547,55.3906 C1008.2161,58.4635 1006.7969,62.8125 1006.7969,68.4375 L1006.7969,78.75 C1006.7969,84.2708 1008.3463,88.5417 1011.4453,91.5625 C1014.5443,94.5833 1018.8802,96.0938 1024.4531,96.0938 C1027.3176,96.0938 1030.1563,95.5859 1032.9688,94.5703 C1035.7813,93.5547 1038.3333,92.1094 1040.625,90.2344 L1040.625,90.2344 L1054.6094,102.6563 L1054.6094,102.6563 C1050.3906,106.5104 1045.651,109.4922 1040.3906,111.6016 C1035.1301,113.7109 1029.8176,114.7656 1024.4531,114.7656 Z" fill="#df2b36" clip-path="url(#life)"/></svg><h1>Connector</h1></header>
<section aria-label="Connector status">
  <dl class="status-grid" role="status">
    <div><dt>Account</dt><dd><strong id="account-status">Checking…</strong><span id="account-detail"></span></dd></div>
    <div><dt>This computer</dt><dd><strong id="computer-status">Checking…</strong><span id="computer-detail"></span></dd></div>
    <div><dt>Football Life</dt><dd><strong id="game-status">Checking…</strong><span id="game-detail"></span></dd></div>
  </dl>
  <div id="recovery">
    <p id="next-step" role="status">Checking Connector status…</p>
    <div>
      <button id="connect" hidden>Connect my account</button><button id="reauthorize" hidden>Sign in again</button>
      <button id="bind" hidden>Link this browser</button><button id="reject" class="secondary" hidden>Decline request</button>
      <button id="cancel-sign-in" class="secondary" hidden>Cancel sign-in</button>
      <button id="recover" hidden>Check for a saved result</button><button id="abandon" class="secondary" hidden>Cancel and replay</button><button id="open-site" hidden>Open website</button>
      <button id="archive-match" class="secondary" hidden>Archive local match</button>
      <button id="archive-result" class="secondary" hidden>Keep local result and continue</button>
    </div>
    <p id="recovery-feedback" role="status"></p>
    <p id="other-results" role="status" hidden></p>
  </div>
  <p id="error" role="alert"></p>
</section>
<details class="settings" id="setup"><summary>Football Life setup</summary>
  <p id="game-settings-note"></p>
  <form id="game"><label for="game-dir">Folder containing FL_2027.exe</label><input id="game-dir" placeholder="D:\Games\SP Football Life 2027" required><button type="button" class="secondary" id="browse" disabled>Choose folder</button><button id="save-game" disabled>Check and save</button></form>
</details>
<details class="settings" id="connector-settings"><summary>Connector settings</summary>
  <form id="platform" hidden><label for="origin">Wonderkid website</label><input id="origin" type="url" placeholder="https://wonderkid.life" required><button id="save-site" disabled>Save website</button></form>
  <p id="connector-settings-note"></p>
  <button id="disconnect" class="secondary" hidden>Sign out on this computer</button><button id="stop" class="secondary" hidden>Close Connector</button>
</details></main>
<script nonce="${nonce}">
const $=id=>document.getElementById(id);
const section=new URLSearchParams(location.search).get('section');
let state,gameDirty=false,originDirty=false,refreshTimer,closed=false,working=false,statusRequest=0,actionError='';
let unsupportedFolder='';
let noResultForSession=null;
const statusTimeout=20000;
async function api(route,body){const r=await fetch('/api/'+route,{method:body===undefined?'GET':'POST',headers:body===undefined?{}:{'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body)});const v=await r.json();if(!r.ok)throw Object.assign(Error(v.message||v.error||'The action could not be completed.'),{code:v.code});return v}
function error(e){if(!closed){actionError=e.message;$('error').textContent=actionError}}
function setText(id,text){const element=$(id);if(element.textContent!==text)element.textContent=text}
function setStatus(id,label,detail='',tone='neutral'){
  setText(id+'-status',label);
  setText(id+'-detail',detail);
  $(id+'-status').dataset.tone=tone;
}
function setRecoveryFeedback(message,tone='ok'){
  setText('recovery-feedback',message);
  $('recovery-feedback').dataset.tone=tone;
}
function websiteConnection(){
  const seen=Date.parse(state.lastConnectedAt);
  if(Number.isFinite(seen))return Date.now()-seen<statusTimeout?'connected':'offline';
  return state.lastError?.code==='CONNECTION_FAILED'?'offline':'waiting';
}
function renderStatus(){
  if(!state)return;
  if(state.authorizing)setStatus('account','Sign-in in progress',state.account?.email,'attention');
  else if(state.signInRequired)setStatus('account','Sign-in needed',state.account?.email,'attention');
  else if(state.account)setStatus('account','Signed in',state.account.email,'ok');
  else setStatus('account','Signed out');

  const connection=websiteConnection();
  if(!state.origin)setStatus('computer','Website setup needed');
  else if(state.signInRequired||!state.account)setStatus('computer','Disconnected');
  else if(connection==='connected')setStatus('computer','Connected',state.pendingIntent?'Browser link requested':'','ok');
  else if(connection==='offline')setStatus('computer','Offline',state.lastConnectedAt?'Last connected at '+new Date(state.lastConnectedAt).toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'}):'','attention');
  else setStatus('computer','Waiting for website');

  if(state.pendingResults)setStatus('game','Result waiting to sync','','attention');
  else if(state.gameRunning===null)setStatus('game','Game status unavailable','Connector could not verify whether Football Life is closed','attention');
  else if(state.gameRunning)setStatus('game','Running');
  else if(state.unfinished&&state.native?.readyToLaunch&&!state.matchLaunched)setStatus('game','Match ready','','ok');
  else if(state.unfinished)setStatus('game','Match pending','Football Life is closed','attention');
  else if(state.native?.configured)setStatus('game','Closed');
  else if(state.native)setStatus('game','Setup needed');
  else setStatus('game','Status unavailable','','attention');
}
const primaryButtons={connect:'connect',reauthorize:'reauthorize',bind:'bind',reject:'reject',cancelSignIn:'cancel-sign-in',recover:'recover',abandon:'abandon',archive:'archive-match',archiveResult:'archive-result',openSite:'open-site'};
function nextStep(){
  if(closed)return ['You can close this window.',[]];
  if(!state)return ['Open Connector again to check its status.',[]];
  if(state.authorizing)return ['Finish signing in in your browser.',['cancelSignIn']];
  if(state.operating)return ['Connector is checking or closing the match. This window will update when it finishes.',[]];
  if(state.signInRequired)return [state.unfinished?'Reconnect the account and computer that prepared this match.':'Reconnect this computer to your Wonderkid account.',['reauthorize','archive']];
  if(state.pendingIntent){
    if(state.actions?.bind)return ['Link the browser session that requested access to this computer.',['bind','reject']];
    if(!state.account&&state.gameRunning)return ['Close Football Life before linking this browser.',['reject']];
    return ['Connector will make the browser link available after the current action.',['reject']];
  }
  if(state.pendingResults)return [state.blockedResults
    ?'A saved result needs attention. Its local copy is still available.'
    :websiteConnection()==='connected'?'Connector will retry sending the saved result. You can also retry now.':'Connector will send the saved result when this computer reconnects.', ['recover','abandon','archiveResult']];
  if(state.unfinished&&state.gameRunning===null)return ['Close Football Life and wait for Connector to verify that it has stopped.',['recover']];
  if(state.unfinished&&state.gameRunning)return [section==='recovery'?'Football Life is still running. Finish the match in the game or close it to cancel.':'Continue in Football Life.',[]];
  if(state.unfinished&&state.native?.readyToLaunch&&!state.matchLaunched&&section!=='recovery')return ['Open Football Life from your career to play this match.',['openSite']];
  if(state.unfinished){
    if(state.actions?.abandon)return [noResultForSession
      ? 'Cancel this attempt to prepare the same fixture again.'
      : 'Check for a saved result. If you quit before full time, you can cancel and replay this fixture.', ['recover','abandon']];
    return ['Check for a saved result from this match.',['recover']];
  }
  if(!state.origin)return ['Enter the Wonderkid website address in Connector settings.',[]];
  if(!state.account)return state.gameRunning?['Close Football Life to connect an account.',[]]:['Sign in to connect this computer to Wonderkid.',['connect']];
  if(state.gameRunning)return ['Continue in Football Life.',[]];
  if(section==='recovery')return ['There is no local match waiting to recover.',['openSite']];
  if(!state.native?.configured)return [state.native?.unsupportedGameRelease||'Choose the SP Football Life 2027 folder containing FL_2027.exe.',[]];
  if(websiteConnection()!=='connected')return ['Connector will retry its website connection automatically.',[]];
  return ['Open your career to prepare a match.',['openSite']];
}
function renderActions(){
  const disabled=closed||working;
  const [instruction,primary]=nextStep();
  setText('next-step',instruction);
  const showButton=(id,visible)=>{const button=$(id);button.hidden=closed||!visible;button.disabled=disabled||!visible};
  for(const [action,id] of Object.entries(primaryButtons)){
    const permitted=action==='openSite'?Boolean(state?.origin):state?.actions?.[action];
    showButton(id,primary.includes(action)&&permitted);
  }
  const recover=$('recover'),abandon=$('abandon');
  const replayFirst=Boolean(noResultForSession && !abandon.hidden && !state?.pendingResults);
  const first=replayFirst?abandon:recover, second=replayFirst?recover:abandon;
  if(first.nextElementSibling!==second)second.before(first);
  recover.className=replayFirst?'secondary':'';
  abandon.className=replayFirst||recover.hidden?'':'secondary';
  setText('recover',state?.pendingResults?'Sync saved result':'Check for a saved result');
  setText('reauthorize',state?.unfinished?'Sign in again':'Reconnect this computer');
  $('other-results').hidden=!state?.otherResults;
  setText('other-results',state?.otherResults?'Saved results from another account or device are still stored on this computer.':'');
  showButton('disconnect',state?.actions?.disconnect);
  showButton('stop',state?.actions?.stop);
  setText('connector-settings-note',state?.gameRunning?'Close Football Life to close Connector.':state?.unfinished?'Connector keeps your pending match when it closes.':'');
  $('save-site').disabled=disabled||!state||state.busy||state.authorizing||Boolean(state.account);
  $('game-dir').disabled=closed;
  $('browse').disabled=disabled||!state;
  $('save-game').disabled=disabled||!state||state.busy||state.authorizing||!$('game-dir').value.trim();
  setText('game-settings-note',state?.gameRunning?'Close Football Life before saving the game folder.':state?.unfinished?'Finish or recover the pending match before saving the game folder.':state?.authorizing?'Finish signing in before saving the game folder.':state?.busy?'Wait for the current match operation before saving the game folder.':'');

}
function statusUnavailable(e){
  if(closed)return;
  state=null;
  setStatus('account','Status unavailable');
  setStatus('computer','Connector unreachable','','attention');
  setStatus('game','Status unavailable');
  setText('error',actionError||e.message);
  renderActions();
}
async function refresh(){
  const request=++statusRequest;
  let next;
  try{next=await api('status')}catch(e){if(request===statusRequest)statusUnavailable(e);return}
  if(closed||request!==statusRequest)return;
  state=next;
  if(!state.unfinished||state.pendingResults||state.gameRunning!==false||state.recoverySessionId!==noResultForSession){
    noResultForSession=null;
    if($('recovery-feedback').dataset.tone==='attention')setRecoveryFeedback('');
  }
  renderStatus();
  if(!originDirty)$('origin').value=state.origin||'';
  if(!gameDirty)$('game-dir').value=state.native?.gameDir||'';
  $('platform').hidden=!state.developmentSetup;
  setText('error',actionError||state.lastError?.message||(state.resultErrorCode?'Result sync: '+state.resultErrorCode:''));
  renderActions();
}
async function act(fn,{feedback}={}){
  if(working||closed||!state)return;
  working=true;actionError='';$('error').textContent='';renderActions();
  if(feedback)setText(feedback,'');
  try{await fn()}catch(e){if(feedback)setText(feedback,e.message);else error(e)}
  finally{if(!closed)await refresh();working=false;renderActions()}
}
$('origin').oninput=()=>originDirty=true;$('game-dir').oninput=()=>{gameDirty=true;unsupportedFolder='';renderActions()};
$('platform').onsubmit=e=>{e.preventDefault();act(async()=>{await api('config',{origin:$('origin').value});originDirty=false})};
$('game').onsubmit=e=>{
  e.preventDefault();
  if($('save-game').disabled)return;
  const gameDir=$('game-dir').value;
  return act(async()=>{
    unsupportedFolder='';
    try{await api('game',{gameDir})}
    catch(e){if(e.code==='UNSUPPORTED_GAME_RELEASE')unsupportedFolder=gameDir;throw e}
    if($('game-dir').value===gameDir)gameDirty=false;
  });
};
$('browse').onclick=()=>act(async()=>{const v=await api('choose-folder',{initialDirectory:$('game-dir').value});if(v.path){$('game-dir').value=v.path;gameDirty=true;unsupportedFolder=''}});
$('connect').onclick=()=>act(()=>api('connect',{}));$('open-site').onclick=()=>act(()=>api('open-site',{}));
$('bind').onclick=()=>act(()=>api('bind',{}));$('reject').onclick=()=>act(()=>api('reject',{}));
$('cancel-sign-in').onclick=()=>act(()=>api('cancel-sign-in',{}));
$('disconnect').onclick=()=>act(()=>api('disconnect',{}));$('stop').onclick=()=>act(async()=>{await api('stop',{});closed=true;clearInterval(refreshTimer);setStatus('account','Connector closed');setStatus('computer','Disconnected');setStatus('game','Closed');setText('error','');for(const button of document.querySelectorAll('button'))button.disabled=true});
$('reauthorize').onclick=()=>act(()=>api('reauthorize',{}));
$('archive-match').onclick=()=>{
  if(!confirm('Archive this local match so you can reconnect? Connector keeps a copy of the match record.'))return;
  return act(async()=>{await api('archive-match',{});setRecoveryFeedback('Local match archived. You can reconnect this computer.');});
};
$('archive-result').onclick=()=>{
  if(!confirm('Keep this result on this computer and continue? It will not be added to the career.'))return;
  return act(async()=>{await api('archive-result',{});setRecoveryFeedback('Result archived on this computer. Return to your career to continue.');});
};
$('recover').onclick=async()=>{
  const recover=$('recover');
  const hadFocus=document.activeElement===recover;
  await act(async()=>{
    setRecoveryFeedback('');
    const checkedSession=state.recoverySessionId;
    noResultForSession=null;
    const result=await api('recover',{});
    if(result.resultSynced)setRecoveryFeedback('Match result synced to your career.');
    else if(result.matchClosed)setRecoveryFeedback('Match closed. Return to your career to prepare it again.');
    else {
      noResultForSession=checkedSession;
      setRecoveryFeedback('No saved result was found.','attention');
    }
  });
  const replay=$('abandon');
  if(hadFocus && noResultForSession && !replay.hidden && !replay.disabled &&
      (document.activeElement===document.body || document.activeElement===recover)){
    replay.focus({preventScroll:true});
  }
};
$('abandon').onclick=()=>{
  if(!confirm('Cancel this attempt and replay the same fixture? A saved result will be kept.'))return;
  return act(async()=>{setRecoveryFeedback('');await api('abandon',{});setRecoveryFeedback('Match cancelled. Return to your career to prepare it again.')});
};
(async()=>{
  const token=location.hash.slice(1);
  if(token){history.replaceState(null,'',location.pathname+location.search);await api('session',{token})}
  await refresh();
  if(section==='setup'||state?.account&&!state.native?.configured&&!state.unfinished)$('setup').open=true;
  if(state?.developmentSetup&&!state.origin)$('connector-settings').open=true;
  if(['setup','recovery'].includes(section))$(section).scrollIntoView();
  refreshTimer=setInterval(()=>{if(!closed&&!working)void refresh()},3000);
})().catch(statusUnavailable);
</script></html>`;
}
