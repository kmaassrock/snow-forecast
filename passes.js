// Which multi-resort passes include each resort (2025–26 season, from memory of
// the pass lineups; double-check epicpass.com, ikonpass.com and indyskipass.com,
// since lineups change every year and some partners have blackout or day limits).
// Resorts not listed have none of these passes (Purgatory sells its own Power Pass).
const PASSES = {
  epic: {
    name: 'Epic',
    resorts: ['vail', 'beaver-creek', 'breckenridge', 'keystone', 'crested-butte', 'telluride', 'park-city', 'heavenly', 'northstar', 'kirkwood',
      'stevens-pass'],
  },
  ikon: {
    name: 'Ikon',
    resorts: [
      'winter-park', 'copper-mountain', 'steamboat', 'eldora', 'arapahoe-basin', 'aspen-mountain', 'aspen-highlands', 'buttermilk', 'snowmass',
      'alta', 'snowbird', 'brighton', 'solitude', 'deer-valley', 'snowbasin',
      'palisades-tahoe-olympic-valley', 'palisades-tahoe-alpine-meadows', 'mammoth-mountain', 'june-mountain', 'bear-mountain', 'snow-summit',
      // WA, OR, ID, MT, WY: from the 2026/27 lineups (onthesnow.com buyer's guides, Dec 2026).
      'crystal-mountain', 'summit-at-snoqualmie', 'alpental', 'mt-bachelor', 'schweitzer', 'sun-valley', 'dollar-mountain', 'big-sky', 'jackson-hole',
    ],
  },
  indy: {
    name: 'Indy',
    resorts: ['powderhorn', 'sunlight', 'eagle-point', 'beaver-mountain', 'cherry-peak', 'nordic-valley', 'china-peak', 'mt-shasta',
      // WA, OR, ID, MT, WY: 2026/27 lineup (the buyer's guide lists a sample, so a few may be missing).
      '49-north', 'hurricane-ridge', 'loup-loup-ski-bowl', 'mission-ridge', 'bluewood', 'white-pass', 'hoodoo', 'mt-hood-meadows',
      'brundage-mountain', 'kelly-canyon', 'magic-mountain', 'pomerelle', 'silver-mountain', 'soldier-mountain', 'tamarack',
      'blacktail-mountain', 'lost-trail', 'montana-snowbowl', 'red-lodge-mountain',
      'antelope-butte', 'meadowlark', 'sleeping-giant', 'snow-king', 'white-pine'],
  },
};

const passesFor = (id) => Object.entries(PASSES).filter(([, p]) => p.resorts.includes(id)).map(([k]) => k);

if (typeof module !== 'undefined') module.exports = { PASSES, passesFor };
