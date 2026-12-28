import {
    ChangeEventHandler,
    FunctionComponent,
    KeyboardEvent,
    useMemo,
} from "react";

import TabBar from "../molecules/TabBar";
import ResultPage from "../organisms/ResultPage";

import classes from "./SearchPage.module.css";

import { QueryPanelState } from "../../types";

type SearchPageProps = {
    state: QueryPanelState;
    copyNameHandler: (name: string) => void;
    toggleCollapsedHandler: (index: number) => void;
    deleteSearchResultHander: (index: number) => void;
    searchFieldKeyPressHandler: (
        index: number,
        e: KeyboardEvent<HTMLInputElement>,
    ) => void;
    addTabHandler: () => void;
    deleteTabHandler: (tabIndex: number) => void;
    changeTabHandler: (tabIndex: number) => void;
    tabInputHandler: (
        index: number,
        field: string,
    ) => ChangeEventHandler<HTMLInputElement | HTMLSelectElement>;
    printFormSelectHandler: (
        index: number,
    ) => ChangeEventHandler<HTMLSelectElement>;
};

const searchPage: FunctionComponent<SearchPageProps> = (props) => {
    const {
        state,
        copyNameHandler,
        searchFieldKeyPressHandler,
        changeTabHandler,
        deleteTabHandler,
        toggleCollapsedHandler,
        deleteSearchResultHander,
        tabInputHandler,
        printFormSelectHandler,
    } = props;

    const { tabs, currentTab } = state;

    const panels = useMemo(
        () =>
            tabs.map((tab, index) => {
                return (
                    <ResultPage
                        tab={tab}
                        queryTypeSelectHandler={tabInputHandler(index, "type")}
                        printFormSelectHandler={printFormSelectHandler(index)}
                        onTextInput={tabInputHandler(index, "pattern")}
                        searchFieldKeyPressHandler={(e) =>
                            searchFieldKeyPressHandler(index, e)
                        }
                        copyNameHandler={copyNameHandler}
                        toggleCollapsedHandler={toggleCollapsedHandler}
                        deleteSearchResultHandler={deleteSearchResultHander}
                    />
                );
            }),
        [tabs],
    );

    const tabNames = tabs.map((tab) => tab.title);

    return (
        <div className={classes.Page}>
            <TabBar
                selected={currentTab}
                tabNames={tabNames}
                tabClickHandler={changeTabHandler}
                closeTabHandler={deleteTabHandler}
            />
            <div className={classes.Panel}>
                {panels ? panels[currentTab] : null}
            </div>
        </div>
    );
};

export default searchPage;
