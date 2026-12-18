---
title: 'Changelog 1.22.0: Sankey Export'
description: 'Turn your records into an interactive Sankey diagram and export it as an image.'
pubDate: 2026-12-17
---

**Ready for the end of the year? You can now create a Sankey from Oinkoin.**

Want to see where your money went this year? You can now turn your records into a Sankey diagram and export it as an image.

## How to create a Sankey

1. Open **Records** and choose the period and filters you want to visualize.
2. Tap the three-dot menu and choose **Export Sankey**.
3. Set up the flow:
   - **Income**: group income by category, tags, wallet or title.
   - **Total**: all money flows through the Total node.
   - **Tags**: optionally add a Tags column before categories, or after categories.
   - **Titles**: optionally add the individual expense titles.
   - **Items per column** and **Show amounts**: keep the diagram readable.
   - **Colors**: use category colors or red/green (green income, red expenses).
4. Check the preview. When Titles is on, tap a group, a detail or a flow to expand or collapse it, merge a title into `Others`, or choose which items to show.
5. Tap **Generate** to create a PNG, ready to share. Every export says “Made with Oinkoin”.

## Compose your own flow

The diagram always moves from Income through a single **Total** node to your expenses. Categories are always present, and you can place the optional **Tags** column before or after them:

- Income → Total → Categories
- Income → Total → Tags → Categories
- Income → Total → Categories → Tags
- Income → Total → Categories → Titles
- Income → Total → Tags → Categories → Titles
- Income → Total → Categories → Tags → Titles

Savings appears as an artificial expense category for money you did not spend, and Deficit appears when you spend more than you earn. Expenses are shown in the Categories column, while Titles lets you dig into the individual expenses under each group.

## Interactive preview

Before exporting, the diagram is live. Tap a group to expand or collapse its titles, tap a detail to merge it into its `Others` group, or tap `Others` to choose exactly which titles stay visible. Tap a flow ribbon or a label to bring up the same actions, and pinch to zoom when you want a closer look.

## Readable by design

Small categories and titles are automatically grouped into `Others` so that labels never overlap and no line points to an invisible label. If you pick a small title explicitly, its title and amount are still shown.

## Export and colors

Choose between category colors and a generic red/green scheme — green for income, red for expenses — then tap **Generate**. Oinkoin creates a PNG image ready to share, with a “Made with Oinkoin” signature.

Available in 1.22.0 on Android, F-Droid, Linux and Windows.
