import React from 'react';

// The Leave screen and the My-leave card belong to CMD-191 (their own files). Until those files exist the tab, the route and the card are simply absent:
// import.meta.glob finds nothing instead of failing the build.
const pages = import.meta.glob('./leave/LeavePage.jsx');
const cards = import.meta.glob('./leave/MyLeaveCard.jsx');
export const LeavePage = pages['./leave/LeavePage.jsx'] ? React.lazy(pages['./leave/LeavePage.jsx']) : null;
export const MyLeaveCard = cards['./leave/MyLeaveCard.jsx'] ? React.lazy(cards['./leave/MyLeaveCard.jsx']) : null;
